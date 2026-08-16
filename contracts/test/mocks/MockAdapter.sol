// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import {BaseYieldAdapter} from "../../src/adapters/BaseYieldAdapter.sol";
import {MockERC20} from "./MockERC20.sol";

/// @notice Adapter that simply holds the asset, with hooks to simulate yield, loss and illiquidity.
contract MockAdapter is BaseYieldAdapter {
    uint256 public pendingYield;
    /// @notice Assets the adapter refuses to return, simulating a venue with an exit queue.
    uint256 public lockedAssets;

    constructor(address asset_, address vault_) BaseYieldAdapter(asset_, vault_) {}

    function protocolId() external pure override returns (bytes32) {
        return keccak256("MOCK");
    }

    function totalAssets() public view override returns (uint256) {
        return IERC20(asset).balanceOf(address(this));
    }

    function deposit(uint256 amount) external override onlyVault returns (uint256) {
        return amount;
    }

    function withdraw(uint256 amount) external override onlyVault returns (uint256) {
        uint256 balance = IERC20(asset).balanceOf(address(this));
        uint256 free = balance > lockedAssets ? balance - lockedAssets : 0;
        uint256 payout = amount < free ? amount : free;
        if (payout > 0) IERC20(asset).transfer(vault, payout);
        return payout;
    }

    function withdrawAll() external override onlyVault returns (uint256) {
        return _sweepToVault();
    }

    function harvest() external override onlyVault returns (uint256 harvested) {
        if (pendingYield > 0) {
            MockERC20(asset).mint(vault, pendingYield);
            harvested = pendingYield;
            pendingYield = 0;
        }
    }

    function setPendingYield(uint256 amount) external {
        pendingYield = amount;
    }

    function setLockedAssets(uint256 amount) external {
        lockedAssets = amount;
    }

    /// @notice Simulates a venue loss by burning part of the position.
    function simulateLoss(uint256 amount) external {
        MockERC20(asset).burn(address(this), amount);
    }

    /// @notice Simulates in-place yield accrual (e.g. a rebasing or exchange-rate venue).
    function simulateGain(uint256 amount) external {
        MockERC20(asset).mint(address(this), amount);
    }
}
