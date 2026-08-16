// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice Minimal surface every AtlasDefi yield venue must expose to a vault.
/// @dev Adapters are trusted only for accounting of their own venue: they can never
///      receive funds from anywhere except their vault, and can only send funds back to it.
interface IYieldAdapter {
    /// @notice Underlying asset the adapter accepts and returns.
    function asset() external view returns (address);

    /// @notice The only address allowed to deposit into / withdraw from this adapter.
    function vault() external view returns (address);

    /// @notice Stable identifier of the venue, e.g. keccak256("VENUS_SUPPLY").
    function protocolId() external view returns (bytes32);

    /// @notice Assets currently held by the adapter, valued in `asset`.
    /// @dev Must not revert and must never over-report; may be a conservative estimate.
    function totalAssets() external view returns (uint256);

    /// @notice Deploys `amount` of `asset` (already transferred in by the vault) into the venue.
    /// @return deployed Amount actually deployed, valued in `asset`.
    function deposit(uint256 amount) external returns (uint256 deployed);

    /// @notice Unwinds up to `amount` of `asset` and sends it to the vault.
    /// @return withdrawn Amount actually sent to the vault.
    function withdraw(uint256 amount) external returns (uint256 withdrawn);

    /// @notice Unwinds the whole position and sends everything to the vault.
    /// @return withdrawn Amount actually sent to the vault.
    function withdrawAll() external returns (uint256 withdrawn);

    /// @notice Realises venue rewards into `asset` and sends them to the vault.
    /// @return harvested Amount of `asset` sent to the vault.
    function harvest() external returns (uint256 harvested);
}
