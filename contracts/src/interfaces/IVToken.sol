// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice Subset of the Venus vToken (Compound v2 fork) interface used by AtlasDefi.
interface IVToken {
    /// @notice Supplies `mintAmount` of the underlying and mints vTokens. Returns 0 on success.
    function mint(uint256 mintAmount) external returns (uint256);

    /// @notice Redeems enough vTokens to receive `redeemAmount` of underlying. Returns 0 on success.
    function redeemUnderlying(uint256 redeemAmount) external returns (uint256);

    /// @notice Redeems `redeemTokens` vTokens for underlying. Returns 0 on success.
    function redeem(uint256 redeemTokens) external returns (uint256);

    /// @notice Cached exchange rate, scaled by 1e18 adjusted for decimals. View, may lag a block.
    function exchangeRateStored() external view returns (uint256);

    /// @notice Underlying token supplied to this market.
    function underlying() external view returns (address);

    function balanceOf(address owner) external view returns (uint256);

    function supplyRatePerBlock() external view returns (uint256);
}
