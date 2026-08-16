// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "openzeppelin-contracts/contracts/utils/math/Math.sol";

import {BaseYieldAdapter} from "./BaseYieldAdapter.sol";
import {IVToken} from "../interfaces/IVToken.sol";
import {IYieldAdapter} from "../interfaces/IYieldAdapter.sol";

/// @title VenusSupplyAdapter
/// @notice Supplies a stablecoin to a Venus market and holds the resulting vTokens.
/// @dev Supply-only: the adapter never enters a market as collateral and never borrows, so the
///      position cannot be liquidated. The only losses possible are a Venus-side shortfall.
contract VenusSupplyAdapter is BaseYieldAdapter {
    using SafeERC20 for IERC20;
    using Math for uint256;

    bytes32 public constant PROTOCOL_ID = keccak256("VENUS_SUPPLY");

    IVToken public immutable vToken;

    error MintFailed(uint256 errorCode);
    error RedeemFailed(uint256 errorCode);
    error UnderlyingMismatch();

    constructor(address asset_, address vault_, address vToken_) BaseYieldAdapter(asset_, vault_) {
        if (vToken_ == address(0)) revert ZeroAddress();
        if (IVToken(vToken_).underlying() != asset_) revert UnderlyingMismatch();
        vToken = IVToken(vToken_);
    }

    /// @inheritdoc IYieldAdapter
    function protocolId() external pure override returns (bytes32) {
        return PROTOCOL_ID;
    }

    /// @inheritdoc IYieldAdapter
    /// @dev Uses the cached exchange rate, so the value is never inflated by an in-flight accrual.
    function totalAssets() public view override returns (uint256) {
        uint256 vBalance = vToken.balanceOf(address(this));
        if (vBalance == 0) return IERC20(asset).balanceOf(address(this));
        return IERC20(asset).balanceOf(address(this)) + vBalance.mulDiv(vToken.exchangeRateStored(), 1e18);
    }

    /// @inheritdoc IYieldAdapter
    function deposit(uint256 amount) external override onlyVault returns (uint256 deployed) {
        uint256 balance = IERC20(asset).balanceOf(address(this));
        deployed = amount < balance ? amount : balance;
        if (deployed == 0) return 0;

        IERC20(asset).forceApprove(address(vToken), deployed);
        uint256 errorCode = vToken.mint(deployed);
        if (errorCode != 0) revert MintFailed(errorCode);
        IERC20(asset).forceApprove(address(vToken), 0);
    }

    /// @inheritdoc IYieldAdapter
    function withdraw(uint256 amount) external override onlyVault returns (uint256 withdrawn) {
        uint256 idle = IERC20(asset).balanceOf(address(this));
        if (idle < amount) {
            uint256 supplied = totalAssets() - idle;
            uint256 target = amount - idle < supplied ? amount - idle : supplied;
            if (target > 0) {
                uint256 errorCode = vToken.redeemUnderlying(target);
                if (errorCode != 0) revert RedeemFailed(errorCode);
            }
        }
        withdrawn = _sweepToVault();
    }

    /// @inheritdoc IYieldAdapter
    function withdrawAll() external override onlyVault returns (uint256 withdrawn) {
        uint256 vBalance = vToken.balanceOf(address(this));
        if (vBalance > 0) {
            uint256 errorCode = vToken.redeem(vBalance);
            if (errorCode != 0) revert RedeemFailed(errorCode);
        }
        withdrawn = _sweepToVault();
    }

    /// @inheritdoc IYieldAdapter
    /// @dev Venus supply interest compounds inside the exchange rate, so there is nothing to
    ///      claim: yield shows up in `totalAssets()` automatically. Any stray underlying that
    ///      was airdropped or left behind is swept back to the vault.
    function harvest() external override onlyVault returns (uint256 harvested) {
        harvested = _sweepToVault();
    }
}
