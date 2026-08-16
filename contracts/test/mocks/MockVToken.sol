// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC20} from "openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import {MockERC20} from "./MockERC20.sol";

/// @notice Compound-v2-style money market with a mutable exchange rate, used to simulate Venus.
contract MockVToken is ERC20 {
    IERC20 public immutable underlyingToken;
    uint256 public exchangeRate = 1e18;
    uint256 public mintError;
    uint256 public redeemError;
    /// @notice Simulates a market with less underlying than it owes (a Venus-side shortfall).
    bool public illiquid;

    constructor(address underlying_) ERC20("Mock vToken", "vMOCK") {
        underlyingToken = IERC20(underlying_);
    }

    function underlying() external view returns (address) {
        return address(underlyingToken);
    }

    function exchangeRateStored() external view returns (uint256) {
        return exchangeRate;
    }

    function supplyRatePerBlock() external pure returns (uint256) {
        return 1e10;
    }

    function setExchangeRate(uint256 rate) external {
        exchangeRate = rate;
    }

    function setMintError(uint256 code) external {
        mintError = code;
    }

    function setRedeemError(uint256 code) external {
        redeemError = code;
    }

    function setIlliquid(bool value) external {
        illiquid = value;
    }

    /// @notice Simulates interest accrual by raising the exchange rate and minting the underlying.
    function accrue(uint256 bps) external {
        uint256 supplied = underlyingToken.balanceOf(address(this));
        uint256 interest = (supplied * bps) / 10_000;
        MockERC20(address(underlyingToken)).mint(address(this), interest);
        exchangeRate = supplied == 0 ? exchangeRate : ((supplied + interest) * 1e18) / totalSupply();
    }

    function mint(uint256 mintAmount) external returns (uint256) {
        if (mintError != 0) return mintError;
        underlyingToken.transferFrom(msg.sender, address(this), mintAmount);
        _mint(msg.sender, (mintAmount * 1e18) / exchangeRate);
        return 0;
    }

    function redeemUnderlying(uint256 redeemAmount) external returns (uint256) {
        if (redeemError != 0) return redeemError;
        if (illiquid) return 1;
        _burn(msg.sender, (redeemAmount * 1e18) / exchangeRate);
        underlyingToken.transfer(msg.sender, redeemAmount);
        return 0;
    }

    function redeem(uint256 redeemTokens) external returns (uint256) {
        if (redeemError != 0) return redeemError;
        if (illiquid) return 1;
        _burn(msg.sender, redeemTokens);
        underlyingToken.transfer(msg.sender, (redeemTokens * exchangeRate) / 1e18);
        return 0;
    }
}
