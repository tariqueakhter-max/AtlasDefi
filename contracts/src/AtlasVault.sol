// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC4626} from "openzeppelin-contracts/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20} from "openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {AccessControl} from "openzeppelin-contracts/contracts/access/AccessControl.sol";
import {Pausable} from "openzeppelin-contracts/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
import {Math} from "openzeppelin-contracts/contracts/utils/math/Math.sol";

import {IYieldAdapter} from "./interfaces/IYieldAdapter.sol";

/// @title AtlasVault
/// @notice ERC-4626 vault that routes a single stable asset into whitelisted yield adapters.
/// @dev Safety model:
///      - `DEFAULT_ADMIN_ROLE` (intended to be a timelock + multisig) is the only role that can
///        whitelist adapters or change economic parameters.
///      - `STRATEGIST_ROLE` can only move funds between the vault and already-whitelisted
///        adapters. It can never move funds to an arbitrary address.
///      - `GUARDIAN_ROLE` can pause deposits and pull every adapter position back into the vault.
///        It can never move funds out of the vault.
///      - Pausing never blocks withdrawals: users can always exit.
///
///      Fee model: a profit-only fee is charged when a holder exits, paid in the vault asset
///      directly to `feeRecipient`. Each holder has an average cost basis, so the fee applies to
///      `assets - basis` and is zero for a flat or losing position. Because the fee is taken out
///      of the redeemed assets, `withdraw`/`redeem` return assets net of fee; use
///      `previewExit` to show the exact net amount to a user before they sign.
contract AtlasVault is ERC4626, AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using Math for uint256;

    bytes32 public constant STRATEGIST_ROLE = keccak256("STRATEGIST_ROLE");
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    uint256 public constant MAX_BPS = 10_000;
    /// @notice Hard ceiling on the profit fee, enforced at the bytecode level.
    uint256 public constant MAX_PROFIT_FEE_BPS = 2_000;
    uint256 public constant MAX_ADAPTERS = 12;

    struct AdapterConfig {
        bool enabled;
        /// @notice Share of `totalAssets()` this adapter may hold, in bps.
        uint16 maxAllocationBps;
        /// @notice Absolute ceiling on the assets this adapter may hold.
        uint256 maxAssets;
    }

    /// @notice Human-readable risk profile of the vault ("guard", "balance", "growth").
    string public riskProfile;

    mapping(address adapter => AdapterConfig config) public adapterConfig;
    address[] private _adapters;

    /// @notice Total assets a holder paid for the shares they currently hold.
    /// @dev Follows shares on transfer, so the fee cannot be avoided by moving shares.
    mapping(address holder => uint256 assets) public costBasis;

    /// @notice Global TVL cap. Deposits revert once `totalAssets()` would exceed it.
    uint256 public depositCap;
    /// @notice Per-transaction deposit ceiling, a blast radius limit for novice users.
    uint256 public maxDepositPerTx;
    /// @notice Fee on realised profit at exit, in bps. Never charged on principal.
    uint256 public profitFeeBps;
    address public feeRecipient;

    /// @dev Assets sent to the receiver by the last `_withdraw`, net of the profit fee.
    uint256 private transient _netAssetsOut;

    event AdapterSet(address indexed adapter, bool enabled, uint16 maxAllocationBps, uint256 maxAssets);
    event AdapterRemoved(address indexed adapter);
    event Allocated(address indexed adapter, uint256 assets);
    event Deallocated(address indexed adapter, uint256 assets);
    event Harvested(address indexed adapter, uint256 grossYield);
    event ProfitFeeCharged(address indexed holder, uint256 profit, uint256 fee);
    event EmergencyExit(address indexed caller, uint256 recovered);
    event DepositCapSet(uint256 depositCap, uint256 maxDepositPerTx);
    event ProfitFeeSet(uint256 profitFeeBps, address feeRecipient);
    event RiskProfileSet(string riskProfile);

    error AdapterNotEnabled(address adapter);
    error AdapterAssetMismatch(address adapter);
    error AdapterVaultMismatch(address adapter);
    error AdapterStillFunded(address adapter);
    error AllocationCapExceeded(address adapter, uint256 requested, uint256 allowed);
    error TooManyAdapters();
    error DepositCapExceeded(uint256 requested, uint256 allowed);
    error FeeTooHigh(uint256 requested, uint256 max);
    error ZeroAddress();
    error ZeroAmount();
    error InsufficientLiquidity(uint256 requested, uint256 available);

    constructor(
        IERC20 asset_,
        string memory name_,
        string memory symbol_,
        string memory riskProfile_,
        address admin,
        address feeRecipient_,
        uint256 profitFeeBps_,
        uint256 depositCap_,
        uint256 maxDepositPerTx_
    ) ERC20(name_, symbol_) ERC4626(asset_) {
        if (admin == address(0) || feeRecipient_ == address(0)) revert ZeroAddress();
        if (profitFeeBps_ > MAX_PROFIT_FEE_BPS) revert FeeTooHigh(profitFeeBps_, MAX_PROFIT_FEE_BPS);

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(STRATEGIST_ROLE, admin);
        _grantRole(GUARDIAN_ROLE, admin);

        riskProfile = riskProfile_;
        feeRecipient = feeRecipient_;
        profitFeeBps = profitFeeBps_;
        depositCap = depositCap_;
        maxDepositPerTx = maxDepositPerTx_;

        emit RiskProfileSet(riskProfile_);
        emit DepositCapSet(depositCap_, maxDepositPerTx_);
        emit ProfitFeeSet(profitFeeBps_, feeRecipient_);
    }

    // --------------------------------------------------------------------- //
    // Accounting                                                            //
    // --------------------------------------------------------------------- //

    /// @notice Idle assets sitting in the vault, not deployed to any venue.
    function idleAssets() public view returns (uint256) {
        return IERC20(asset()).balanceOf(address(this));
    }

    /// @notice Assets an adapter reports holding, valued in the vault asset.
    function adapterAssets(address adapter) external view returns (uint256) {
        return IYieldAdapter(adapter).totalAssets();
    }

    /// @inheritdoc ERC4626
    function totalAssets() public view override returns (uint256 total) {
        total = idleAssets();
        uint256 length = _adapters.length;
        for (uint256 i; i < length; ++i) {
            total += IYieldAdapter(_adapters[i]).totalAssets();
        }
    }

    function adapters() external view returns (address[] memory) {
        return _adapters;
    }

    function adapterCount() external view returns (uint256) {
        return _adapters.length;
    }

    /// @notice Assets `adapter` may still receive given its caps.
    function availableAllocation(address adapter) public view returns (uint256) {
        AdapterConfig memory config = adapterConfig[adapter];
        if (!config.enabled) return 0;

        uint256 held = IYieldAdapter(adapter).totalAssets();
        uint256 byBps = totalAssets().mulDiv(config.maxAllocationBps, MAX_BPS);
        uint256 ceiling = byBps < config.maxAssets ? byBps : config.maxAssets;
        return held >= ceiling ? 0 : ceiling - held;
    }

    /// @notice Breaks down what a holder would receive for redeeming `shares`.
    /// @return grossAssets Value of the shares before the profit fee.
    /// @return profit Realised profit against the holder's average cost basis.
    /// @return fee Profit fee paid to `feeRecipient`.
    /// @return netAssets Assets the holder actually receives.
    function previewExit(address holder, uint256 shares)
        public
        view
        returns (uint256 grossAssets, uint256 profit, uint256 fee, uint256 netAssets)
    {
        grossAssets = previewRedeem(shares);
        (profit, fee) = _feeOnExit(holder, shares, grossAssets);
        netAssets = grossAssets - fee;
    }

    function _feeOnExit(address holder, uint256 shares, uint256 grossAssets)
        private
        view
        returns (uint256 profit, uint256 fee)
    {
        uint256 balance = balanceOf(holder);
        if (balance == 0 || shares == 0) return (0, 0);

        uint256 basis = costBasis[holder].mulDiv(shares, balance);
        if (grossAssets <= basis) return (0, 0);

        profit = grossAssets - basis;
        fee = profit.mulDiv(profitFeeBps, MAX_BPS);
    }

    // --------------------------------------------------------------------- //
    // ERC-4626 limits                                                       //
    // --------------------------------------------------------------------- //

    /// @inheritdoc ERC4626
    function maxDeposit(address) public view override returns (uint256) {
        if (paused()) return 0;
        uint256 total = totalAssets();
        if (total >= depositCap) return 0;
        uint256 room = depositCap - total;
        return room < maxDepositPerTx ? room : maxDepositPerTx;
    }

    /// @inheritdoc ERC4626
    function maxMint(address receiver) public view override returns (uint256) {
        return previewDeposit(maxDeposit(receiver));
    }

    // --------------------------------------------------------------------- //
    // User flows                                                            //
    // --------------------------------------------------------------------- //

    function _deposit(address caller, address receiver, uint256 assets, uint256 shares)
        internal
        override
        whenNotPaused
        nonReentrant
    {
        if (assets == 0 || shares == 0) revert ZeroAmount();
        uint256 allowed = maxDeposit(receiver);
        if (assets > allowed) revert DepositCapExceeded(assets, allowed);

        costBasis[receiver] += assets;
        super._deposit(caller, receiver, assets, shares);
    }

    /// @inheritdoc ERC4626
    /// @dev Returns the assets actually received, i.e. net of the profit fee.
    function redeem(uint256 shares, address receiver, address owner) public override returns (uint256) {
        super.redeem(shares, receiver, owner);
        return _netAssetsOut;
    }

    /// @dev Withdrawals stay open while paused. Liquidity is sourced from adapters on demand, in
    ///      registration order, so a user never has to wait for a strategist to act.
    ///      `assets` is the gross value of the burned shares; the holder receives it net of the
    ///      profit fee, which is sent to `feeRecipient` in the vault asset.
    function _withdraw(address caller, address receiver, address owner, uint256 assets, uint256 shares)
        internal
        override
        nonReentrant
    {
        uint256 idle = idleAssets();
        if (idle < assets) {
            _pullFromAdapters(assets - idle);
            idle = idleAssets();
            if (idle < assets) revert InsufficientLiquidity(assets, idle);
        }

        (uint256 profit, uint256 fee) = _feeOnExit(owner, shares, assets);
        _reduceBasis(owner, shares);

        if (caller != owner) _spendAllowance(owner, caller, shares);
        _burn(owner, shares);

        uint256 net = assets - fee;
        _netAssetsOut = net;
        IERC20(asset()).safeTransfer(receiver, net);
        if (fee > 0) {
            IERC20(asset()).safeTransfer(feeRecipient, fee);
            emit ProfitFeeCharged(owner, profit, fee);
        }

        emit Withdraw(caller, receiver, owner, net, shares);
    }

    /// @dev Consumes the share of `holder`'s cost basis attributable to `shares`.
    function _reduceBasis(address holder, uint256 shares) private {
        uint256 balance = balanceOf(holder);
        if (balance == 0) return;

        uint256 basis = costBasis[holder];
        uint256 consumed = shares >= balance ? basis : basis.mulDiv(shares, balance);
        costBasis[holder] = basis - consumed;
    }

    /// @dev Cost basis follows shares on transfer, so a holder cannot reset it by moving shares.
    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0) && value > 0) {
            uint256 fromBalance = balanceOf(from);
            if (fromBalance > 0) {
                uint256 basis = costBasis[from];
                uint256 moved = value >= fromBalance ? basis : basis.mulDiv(value, fromBalance);
                costBasis[from] = basis - moved;
                costBasis[to] += moved;
            }
        }
        super._update(from, to, value);
    }

    /// @dev Unwinds `needed` assets from adapters in registration order.
    function _pullFromAdapters(uint256 needed) private {
        uint256 length = _adapters.length;
        for (uint256 i; i < length && needed > 0; ++i) {
            address adapter = _adapters[i];
            uint256 held = IYieldAdapter(adapter).totalAssets();
            if (held == 0) continue;

            uint256 target = held < needed ? held : needed;
            uint256 before = idleAssets();
            IYieldAdapter(adapter).withdraw(target);
            uint256 received = idleAssets() - before;
            emit Deallocated(adapter, received);

            needed = received >= needed ? 0 : needed - received;
        }
    }

    // --------------------------------------------------------------------- //
    // Strategist actions (bounded by the adapter whitelist)                 //
    // --------------------------------------------------------------------- //

    /// @notice Moves idle assets into a whitelisted adapter.
    function allocate(address adapter, uint256 assets) external onlyRole(STRATEGIST_ROLE) whenNotPaused nonReentrant {
        if (!adapterConfig[adapter].enabled) revert AdapterNotEnabled(adapter);
        if (assets == 0) revert ZeroAmount();

        uint256 available = availableAllocation(adapter);
        if (assets > available) revert AllocationCapExceeded(adapter, assets, available);

        uint256 idle = idleAssets();
        if (assets > idle) revert InsufficientLiquidity(assets, idle);

        IERC20(asset()).safeTransfer(adapter, assets);
        IYieldAdapter(adapter).deposit(assets);
        emit Allocated(adapter, assets);
    }

    /// @notice Pulls assets back from an adapter into the vault. Allowed while paused.
    function deallocate(address adapter, uint256 assets) external onlyRole(STRATEGIST_ROLE) nonReentrant {
        if (adapter == address(0)) revert ZeroAddress();
        if (assets == 0) revert ZeroAmount();

        uint256 before = idleAssets();
        IYieldAdapter(adapter).withdraw(assets);
        emit Deallocated(adapter, idleAssets() - before);
    }

    /// @notice Realises venue rewards into the vault.
    /// @dev No fee is taken here: the whole harvest lifts the share price, and the profit fee is
    ///      charged only when a holder exits.
    function harvest(address adapter) external onlyRole(STRATEGIST_ROLE) nonReentrant returns (uint256 gross) {
        if (adapter == address(0)) revert ZeroAddress();

        uint256 before = idleAssets();
        IYieldAdapter(adapter).harvest();
        gross = idleAssets() - before;
        emit Harvested(adapter, gross);
    }

    // --------------------------------------------------------------------- //
    // Guardian actions                                                      //
    // --------------------------------------------------------------------- //

    /// @notice Pauses deposits and allocation. Withdrawals remain open.
    function pause() external onlyRole(GUARDIAN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _unpause();
    }

    /// @notice Pulls every adapter position back into the vault and pauses new deposits.
    /// @dev Funds can only ever land in this vault, never at a guardian-chosen address.
    function emergencyExit() external onlyRole(GUARDIAN_ROLE) nonReentrant returns (uint256 recovered) {
        uint256 before = idleAssets();
        uint256 length = _adapters.length;
        for (uint256 i; i < length; ++i) {
            IYieldAdapter(_adapters[i]).withdrawAll();
        }
        recovered = idleAssets() - before;
        if (!paused()) _pause();
        emit EmergencyExit(msg.sender, recovered);
    }

    // --------------------------------------------------------------------- //
    // Admin (timelock + multisig in production)                             //
    // --------------------------------------------------------------------- //

    /// @notice Whitelists an adapter or updates its caps.
    function setAdapter(address adapter, bool enabled, uint16 maxAllocationBps, uint256 maxAssets)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        if (adapter == address(0)) revert ZeroAddress();
        if (maxAllocationBps > MAX_BPS) revert AllocationCapExceeded(adapter, maxAllocationBps, MAX_BPS);

        if (!_isRegistered(adapter)) {
            if (IYieldAdapter(adapter).asset() != asset()) revert AdapterAssetMismatch(adapter);
            if (IYieldAdapter(adapter).vault() != address(this)) revert AdapterVaultMismatch(adapter);
            if (_adapters.length >= MAX_ADAPTERS) revert TooManyAdapters();
            _adapters.push(adapter);
        }

        AdapterConfig storage config = adapterConfig[adapter];
        config.enabled = enabled;
        config.maxAllocationBps = maxAllocationBps;
        config.maxAssets = maxAssets;

        emit AdapterSet(adapter, enabled, maxAllocationBps, maxAssets);
    }

    /// @notice Removes an adapter from the vault. Only possible once it holds nothing.
    function removeAdapter(address adapter) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (IYieldAdapter(adapter).totalAssets() != 0) revert AdapterStillFunded(adapter);

        uint256 length = _adapters.length;
        for (uint256 i; i < length; ++i) {
            if (_adapters[i] != adapter) continue;
            _adapters[i] = _adapters[length - 1];
            _adapters.pop();
            delete adapterConfig[adapter];
            emit AdapterRemoved(adapter);
            return;
        }
        revert AdapterNotEnabled(adapter);
    }

    function setDepositCap(uint256 depositCap_, uint256 maxDepositPerTx_) external onlyRole(DEFAULT_ADMIN_ROLE) {
        depositCap = depositCap_;
        maxDepositPerTx = maxDepositPerTx_;
        emit DepositCapSet(depositCap_, maxDepositPerTx_);
    }

    function setProfitFee(uint256 profitFeeBps_, address feeRecipient_) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (profitFeeBps_ > MAX_PROFIT_FEE_BPS) revert FeeTooHigh(profitFeeBps_, MAX_PROFIT_FEE_BPS);
        if (feeRecipient_ == address(0)) revert ZeroAddress();

        profitFeeBps = profitFeeBps_;
        feeRecipient = feeRecipient_;
        emit ProfitFeeSet(profitFeeBps_, feeRecipient_);
    }

    function setRiskProfile(string calldata riskProfile_) external onlyRole(DEFAULT_ADMIN_ROLE) {
        riskProfile = riskProfile_;
        emit RiskProfileSet(riskProfile_);
    }

    /// @dev Virtual shares offset, mitigating the ERC-4626 first-depositor inflation attack.
    function _decimalsOffset() internal pure override returns (uint8) {
        return 3;
    }

    function _isRegistered(address adapter) private view returns (bool) {
        uint256 length = _adapters.length;
        for (uint256 i; i < length; ++i) {
            if (_adapters[i] == adapter) return true;
        }
        return false;
    }
}
