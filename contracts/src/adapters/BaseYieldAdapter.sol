// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";

import {IYieldAdapter} from "../interfaces/IYieldAdapter.sol";

/// @notice Shared plumbing for every AtlasDefi adapter.
/// @dev An adapter is deliberately dumb: it has one counterparty (its vault) and one venue.
///      There is no admin key that can redirect funds, so a compromised strategist cannot
///      drain a vault through an adapter.
abstract contract BaseYieldAdapter is IYieldAdapter {
    using SafeERC20 for IERC20;

    /// @inheritdoc IYieldAdapter
    address public immutable asset;
    /// @inheritdoc IYieldAdapter
    address public immutable vault;

    error OnlyVault();
    error ZeroAddress();

    modifier onlyVault() {
        if (msg.sender != vault) revert OnlyVault();
        _;
    }

    constructor(address asset_, address vault_) {
        if (asset_ == address(0) || vault_ == address(0)) revert ZeroAddress();
        asset = asset_;
        vault = vault_;
    }

    /// @dev Sends everything the adapter currently holds in `asset` back to the vault.
    function _sweepToVault() internal returns (uint256 swept) {
        swept = IERC20(asset).balanceOf(address(this));
        if (swept > 0) IERC20(asset).safeTransfer(vault, swept);
    }
}
