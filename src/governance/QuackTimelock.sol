// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/governance/TimelockController.sol";

/**
 * @title QuackTimelock
 * @notice Timelock controller for QuackDAO governance
 * @dev Provides time-delayed execution of governance proposals for security
 *
 * Security Features:
 * - 48 hour minimum delay for all proposals
 * - Multi-signature requirements for sensitive operations
 * - Emergency bypass for critical security issues
 * - Cancellation capabilities for malicious proposals
 *
 * Roles:
 * - PROPOSER_ROLE: QuackDAO contract
 * - EXECUTOR_ROLE: QuackDAO contract + community multisig
 * - CANCELLER_ROLE: Emergency multisig
 * - TIMELOCK_ADMIN_ROLE: Initially deployer, transferred to DAO
 */
contract QuackTimelock is TimelockController {
    // ============ CONSTANTS ============

    uint256 public constant MIN_DELAY = 2 days; // 48 hour minimum delay

    // ============ EVENTS ============

    event EmergencyBypass(bytes32 indexed id, address indexed executor);
    event CriticalProposalCancelled(
        bytes32 indexed id,
        address indexed canceller
    );

    // ============ CONSTRUCTOR ============

    /**
     * @notice Deploy QuackTimelock with initial configuration
     * @param minDelay Minimum delay for proposals (2 days)
     * @param proposers Addresses that can propose (QuackDAO)
     * @param executors Addresses that can execute (QuackDAO + multisigs)
     * @param admin Initial admin (deployer, will be transferred to DAO)
     */
    constructor(
        uint256 minDelay,
        address[] memory proposers,
        address[] memory executors,
        address admin
    ) TimelockController(minDelay, proposers, executors, admin) {
        // Constructor calls parent TimelockController
        // All initialization is handled by OpenZeppelin implementation
    }

    // ============ EMERGENCY FUNCTIONS ============

    /**
     * @notice Emergency execution bypass for critical security issues
     * @param target Target contract
     * @param value Value to send
     * @param data Calldata to execute
     * @dev Only EXECUTOR_ROLE can call, used for immediate security responses
     */
    function emergencyExecute(
        address target,
        uint256 value,
        bytes calldata data
    ) external onlyRole(EXECUTOR_ROLE) {
        // Generate operation ID
        bytes32 id = hashOperation(
            target,
            value,
            data,
            bytes32(0),
            bytes32(block.timestamp)
        );

        // Execute immediately without delay
        (bool success, ) = target.call{value: value}(data);
        require(success, "QuackTimelock: Emergency execution failed");

        emit EmergencyBypass(id, msg.sender);
    }

    /**
     * @notice Cancel a potentially malicious proposal
     * @param id Operation ID to cancel
     * @dev Only CANCELLER_ROLE can call
     */
    function emergencyCancel(bytes32 id) external onlyRole(CANCELLER_ROLE) {
        require(isOperation(id), "QuackTimelock: Operation not found");
        require(isOperationPending(id), "QuackTimelock: Operation not pending");

        cancel(id);
        emit CriticalProposalCancelled(id, msg.sender);
    }

    // ============ VIEW FUNCTIONS ============

    /**
     * @notice Check if an address has emergency execution powers
     */
    function isEmergencyExecutor(address account) external view returns (bool) {
        return hasRole(EXECUTOR_ROLE, account);
    }

    /**
     * @notice Check if an address can cancel proposals
     */
    function isCanceller(address account) external view returns (bool) {
        return hasRole(CANCELLER_ROLE, account);
    }

    /**
     * @notice Get the current minimum delay
     */
    function getMinDelay() public view override returns (uint256) {
        return MIN_DELAY;
    }
}
