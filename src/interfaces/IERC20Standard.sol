// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title IERC20Standard
 * @notice Standard ERC20 interface for external tokens (like DUCK chain token)
 * @dev Used for tokens we don't control - only basic ERC20 functionality
 *
 * This interface is used for:
 * - DUCK token (DuckChain native token) for entry fees and betting
 * - Other external tokens that might be used for betting in the future
 */
interface IERC20Standard is IERC20 {
    // Only standard ERC20 functions - no custom functionality
    // This ensures compatibility with any ERC20 token
}
