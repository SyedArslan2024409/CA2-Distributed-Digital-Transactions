// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title UrbanMoveTaxiBooking
 * @notice Prototype smart contract for UrbanMove Taxi Services (Robust Blockchain Solutions).
 *         Automates taxi booking and fare payment between a passenger and a driver.
 *         The fare is locked in escrow when the passenger books and is released
 *         automatically when the journey is confirmed (or after a confirmation window).
 *
 * Privacy note: pickup and drop-off locations are NOT stored in plain text.
 * Only a hash (bytes32) is stored on-chain. The real addresses stay off-chain
 * in UrbanMove's own database, which supports GDPR data minimisation and erasure.
 *
 * Prototype only - not audited, not for production use.
 */
contract UrbanMoveTaxiBooking {
    // ---------------------------------------------------------------
    // Types
    // ---------------------------------------------------------------
    enum Status {
        None,        // 0 - booking does not exist
        Booked,      // 1 - passenger paid into escrow, waiting for driver
        Accepted,    // 2 - driver accepted
        InProgress,  // 3 - journey started
        Completed,   // 4 - driver marked journey complete, waiting for passenger
        Paid,        // 5 - fare released to driver
        Cancelled,   // 6 - cancelled and refunded
        Disputed,    // 7 - passenger raised a dispute
        Resolved     // 8 - operator resolved the dispute
    }

    struct Booking {
        uint256 id;
        address payable passenger;
        address payable driver;
        bytes32 pickupHash;   // hash of pickup address (no personal data on-chain)
        bytes32 dropoffHash;  // hash of drop-off address
        uint256 fare;         // amount held in escrow (wei)
        uint256 createdAt;
        uint256 completedAt;
        Status status;
    }

    // ---------------------------------------------------------------
    // State
    // ---------------------------------------------------------------
    address public owner;                       // UrbanMove operator
    uint256 public commissionPercent = 10;      // UrbanMove commission on each fare
    uint256 public constant MAX_COMMISSION = 20;
    uint256 public constant CANCEL_FEE_PERCENT = 20; // paid to driver if passenger cancels after acceptance
    uint256 public immutable confirmWindow;     // time passenger has to confirm or dispute

    uint256 public bookingCount;
    uint256 public platformBalance;             // commission waiting to be withdrawn

    mapping(address => bool) public verifiedDrivers;
    mapping(uint256 => Booking) public bookings;

    // ---------------------------------------------------------------
    // Events (these are the "outputs" shown in Remix / Ganache logs)
    // ---------------------------------------------------------------
    event DriverVerified(address indexed driver);
    event DriverRevoked(address indexed driver);
    event BookingCreated(uint256 indexed bookingId, address indexed passenger, address indexed driver, uint256 fare);
    event BookingAccepted(uint256 indexed bookingId, address indexed driver);
    event JourneyStarted(uint256 indexed bookingId, uint256 timestamp);
    event JourneyCompleted(uint256 indexed bookingId, uint256 timestamp);
    event PaymentReleased(uint256 indexed bookingId, address indexed driver, uint256 driverAmount, uint256 commission);
    event BookingCancelled(uint256 indexed bookingId, address indexed cancelledBy, uint256 refund, uint256 cancelFee);
    event DisputeRaised(uint256 indexed bookingId, address indexed passenger);
    event DisputeResolved(uint256 indexed bookingId, uint256 driverAmount, uint256 passengerRefund);
    event CommissionWithdrawn(address indexed owner, uint256 amount);

    // ---------------------------------------------------------------
    // Modifiers
    // ---------------------------------------------------------------
    modifier onlyOwner() {
        require(msg.sender == owner, "Only UrbanMove operator");
        _;
    }

    modifier bookingExists(uint256 id) {
        require(id > 0 && id <= bookingCount, "Booking does not exist");
        _;
    }

    modifier onlyPassenger(uint256 id) {
        require(msg.sender == bookings[id].passenger, "Only the passenger");
        _;
    }

    modifier onlyDriver(uint256 id) {
        require(msg.sender == bookings[id].driver, "Only the assigned driver");
        _;
    }

    // ---------------------------------------------------------------
    // Constructor
    // ---------------------------------------------------------------
    /// @param _confirmWindow seconds the passenger has to confirm/dispute (use 86400 in real life, 60 for a demo)
    constructor(uint256 _confirmWindow) {
        require(_confirmWindow > 0, "Window must be > 0");
        owner = msg.sender;
        confirmWindow = _confirmWindow;
    }

    // ---------------------------------------------------------------
    // Operator functions (driver verification)
    // ---------------------------------------------------------------
    function verifyDriver(address driver) external onlyOwner {
        require(driver != address(0), "Invalid address");
        verifiedDrivers[driver] = true;
        emit DriverVerified(driver);
    }

    function revokeDriver(address driver) external onlyOwner {
        verifiedDrivers[driver] = false;
        emit DriverRevoked(driver);
    }

    function setCommission(uint256 percent) external onlyOwner {
        require(percent <= MAX_COMMISSION, "Commission too high");
        commissionPercent = percent;
    }

    // ---------------------------------------------------------------
    // Passenger: create booking (fare goes into escrow)
    // ---------------------------------------------------------------
    function createBooking(address payable driver, bytes32 pickupHash, bytes32 dropoffHash)
        external
        payable
        returns (uint256)
    {
        require(verifiedDrivers[driver], "Driver is not verified");
        require(msg.value > 0, "Fare must be greater than zero");
        require(driver != msg.sender, "Driver cannot book themselves");

        bookingCount++;
        bookings[bookingCount] = Booking({
            id: bookingCount,
            passenger: payable(msg.sender),
            driver: driver,
            pickupHash: pickupHash,
            dropoffHash: dropoffHash,
            fare: msg.value,
            createdAt: block.timestamp,
            completedAt: 0,
            status: Status.Booked
        });

        emit BookingCreated(bookingCount, msg.sender, driver, msg.value);
        return bookingCount;
    }

    // ---------------------------------------------------------------
    // Driver: accept, start, complete
    // ---------------------------------------------------------------
    function acceptBooking(uint256 id) external bookingExists(id) onlyDriver(id) {
        Booking storage b = bookings[id];
        require(b.status == Status.Booked, "Booking not in Booked state");
        require(verifiedDrivers[msg.sender], "Driver is not verified");
        b.status = Status.Accepted;
        emit BookingAccepted(id, msg.sender);
    }

    function startJourney(uint256 id) external bookingExists(id) onlyDriver(id) {
        Booking storage b = bookings[id];
        require(b.status == Status.Accepted, "Booking not accepted");
        b.status = Status.InProgress;
        emit JourneyStarted(id, block.timestamp);
    }

    function completeJourney(uint256 id) external bookingExists(id) onlyDriver(id) {
        Booking storage b = bookings[id];
        require(b.status == Status.InProgress, "Journey not in progress");
        b.status = Status.Completed;
        b.completedAt = block.timestamp;
        emit JourneyCompleted(id, block.timestamp);
    }

    // ---------------------------------------------------------------
    // Payment release
    // ---------------------------------------------------------------
    /// @notice Passenger confirms the journey and releases the fare to the driver.
    function confirmAndPay(uint256 id) external bookingExists(id) onlyPassenger(id) {
        require(bookings[id].status == Status.Completed, "Journey not completed");
        _releasePayment(id);
    }

    /// @notice If the passenger does not confirm or dispute within the window, the driver can claim.
    function claimPayment(uint256 id) external bookingExists(id) onlyDriver(id) {
        Booking storage b = bookings[id];
        require(b.status == Status.Completed, "Journey not completed");
        require(block.timestamp >= b.completedAt + confirmWindow, "Confirmation window still open");
        _releasePayment(id);
    }

    function _releasePayment(uint256 id) internal {
        Booking storage b = bookings[id];
        b.status = Status.Paid; // effects before interaction (reentrancy protection)

        uint256 commission = (b.fare * commissionPercent) / 100;
        uint256 driverAmount = b.fare - commission;
        platformBalance += commission;

        (bool ok, ) = b.driver.call{value: driverAmount}("");
        require(ok, "Payment to driver failed");

        emit PaymentReleased(id, b.driver, driverAmount, commission);
    }

    // ---------------------------------------------------------------
    // Cancellation
    // ---------------------------------------------------------------
    /// @notice Passenger cancels. Free before acceptance; 20% fee to driver after acceptance.
    function cancelBooking(uint256 id) external bookingExists(id) onlyPassenger(id) {
        Booking storage b = bookings[id];
        uint256 fee = 0;

        if (b.status == Status.Booked) {
            fee = 0;
        } else if (b.status == Status.Accepted) {
            fee = (b.fare * CANCEL_FEE_PERCENT) / 100;
        } else {
            revert("Cannot cancel at this stage");
        }

        b.status = Status.Cancelled;
        uint256 refund = b.fare - fee;

        if (fee > 0) {
            (bool okFee, ) = b.driver.call{value: fee}("");
            require(okFee, "Fee transfer failed");
        }
        (bool ok, ) = b.passenger.call{value: refund}("");
        require(ok, "Refund failed");

        emit BookingCancelled(id, msg.sender, refund, fee);
    }

    /// @notice Driver cancels after accepting (before the journey starts). Passenger gets a full refund.
    function driverCancel(uint256 id) external bookingExists(id) onlyDriver(id) {
        Booking storage b = bookings[id];
        require(b.status == Status.Accepted, "Cannot cancel at this stage");

        b.status = Status.Cancelled;
        (bool ok, ) = b.passenger.call{value: b.fare}("");
        require(ok, "Refund failed");

        emit BookingCancelled(id, msg.sender, b.fare, 0);
    }

    // ---------------------------------------------------------------
    // Disputes (operator acts as arbiter in this prototype)
    // ---------------------------------------------------------------
    function raiseDispute(uint256 id) external bookingExists(id) onlyPassenger(id) {
        Booking storage b = bookings[id];
        require(b.status == Status.Completed, "Journey not completed");
        require(block.timestamp < b.completedAt + confirmWindow, "Confirmation window closed");
        b.status = Status.Disputed;
        emit DisputeRaised(id, msg.sender);
    }

    /// @param driverPercent share of the fare (0-100) that goes to the driver; the rest is refunded.
    function resolveDispute(uint256 id, uint256 driverPercent) external onlyOwner bookingExists(id) {
        Booking storage b = bookings[id];
        require(b.status == Status.Disputed, "No open dispute");
        require(driverPercent <= 100, "Percent must be 0-100");

        b.status = Status.Resolved;
        uint256 driverAmount = (b.fare * driverPercent) / 100;
        uint256 refund = b.fare - driverAmount;

        if (driverAmount > 0) {
            (bool okD, ) = b.driver.call{value: driverAmount}("");
            require(okD, "Driver transfer failed");
        }
        if (refund > 0) {
            (bool okP, ) = b.passenger.call{value: refund}("");
            require(okP, "Passenger refund failed");
        }

        emit DisputeResolved(id, driverAmount, refund);
    }

    // ---------------------------------------------------------------
    // Operator: withdraw commission
    // ---------------------------------------------------------------
    function withdrawCommission() external onlyOwner {
        uint256 amount = platformBalance;
        require(amount > 0, "Nothing to withdraw");
        platformBalance = 0;
        (bool ok, ) = payable(owner).call{value: amount}("");
        require(ok, "Withdrawal failed");
        emit CommissionWithdrawn(owner, amount);
    }

    // ---------------------------------------------------------------
    // Helper views
    // ---------------------------------------------------------------
    function contractBalance() external view returns (uint256) {
        return address(this).balance;
    }

    /// @notice Helper to make a location hash inside Remix, e.g. hashLocation("12 Grafton St, Dublin 2")
    function hashLocation(string calldata location) external pure returns (bytes32) {
        return keccak256(abi.encodePacked(location));
    }
}
