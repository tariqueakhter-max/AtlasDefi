// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "openzeppelin-contracts/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "openzeppelin-contracts/contracts/utils/math/Math.sol";

import {BaseYieldAdapter} from "./BaseYieldAdapter.sol";
import {IPancakeRouter02, IPancakePair, IMasterChefV2} from "../interfaces/IPancake.sol";
import {IYieldAdapter} from "../interfaces/IYieldAdapter.sol";

/// @title PancakeV2LPAdapter
/// @notice Single-sided adapter for a PancakeSwap v2 pool of two correlated stable assets.
/// @dev Intended for stable/stable pairs only (e.g. USDT/USDC). Half of the incoming asset is
///      swapped into the pair token, liquidity is added, and the LP token is optionally staked in
///      MasterChef v2 to earn CAKE, which `harvest` sells back into the vault asset.
///
///      Valuation is deliberately conservative: the LP position is priced as
///      `2 * min(normalisedReserveA, normalisedReserveB) * share`, which cannot be pushed above
///      the true value by skewing the pool, so a manipulated pool can only ever under-report.
///      Volatile pairs are out of scope: an unbalanced pool would be valued at the weaker leg.
contract PancakeV2LPAdapter is BaseYieldAdapter {
    using SafeERC20 for IERC20;
    using Math for uint256;

    bytes32 public constant PROTOCOL_ID = keccak256("PANCAKE_V2_LP");
    uint256 public constant MAX_BPS = 10_000;
    /// @notice Upper bound on the configurable slippage tolerance (3%).
    uint256 public constant MAX_SLIPPAGE_BPS = 300;

    IPancakeRouter02 public immutable router;
    IPancakePair public immutable pair;
    IERC20 public immutable pairToken;
    IMasterChefV2 public immutable masterChef;
    IERC20 public immutable rewardToken;
    uint256 public immutable farmPid;
    bool public immutable farmEnabled;
    uint256 public immutable slippageBps;

    /// @notice Swap route used to sell farm rewards into the vault asset, e.g. CAKE -> WBNB -> USDT.
    /// @dev Set once at construction and never mutable, so no admin can reroute swaps.
    address[] private _rewardPath;

    uint256 private immutable _assetUnit;
    uint256 private immutable _pairTokenUnit;

    error SlippageTooHigh(uint256 requested, uint256 max);
    error PairTokenMismatch();
    error FarmLpMismatch();
    error InvalidRewardPath();

    struct Config {
        address asset;
        address vault;
        address router;
        address pair;
        address pairToken;
        address masterChef;
        address rewardToken;
        uint256 farmPid;
        bool farmEnabled;
        uint256 slippageBps;
        /// @notice Route from `rewardToken` to `asset`; ignored when `farmEnabled` is false.
        address[] rewardPath;
    }

    constructor(Config memory config) BaseYieldAdapter(config.asset, config.vault) {
        if (config.router == address(0) || config.pair == address(0) || config.pairToken == address(0)) {
            revert ZeroAddress();
        }
        if (config.slippageBps > MAX_SLIPPAGE_BPS) revert SlippageTooHigh(config.slippageBps, MAX_SLIPPAGE_BPS);

        address token0 = IPancakePair(config.pair).token0();
        address token1 = IPancakePair(config.pair).token1();
        bool assetIsToken0 = token0 == config.asset;
        if (!assetIsToken0 && token1 != config.asset) revert PairTokenMismatch();
        if ((assetIsToken0 ? token1 : token0) != config.pairToken) revert PairTokenMismatch();

        if (config.farmEnabled) {
            if (config.masterChef == address(0) || config.rewardToken == address(0)) revert ZeroAddress();
            if (IMasterChefV2(config.masterChef).lpToken(config.farmPid) != config.pair) revert FarmLpMismatch();

            uint256 pathLength = config.rewardPath.length;
            if (
                pathLength < 2 || config.rewardPath[0] != config.rewardToken
                    || config.rewardPath[pathLength - 1] != config.asset
            ) revert InvalidRewardPath();
            _rewardPath = config.rewardPath;
        }

        router = IPancakeRouter02(config.router);
        pair = IPancakePair(config.pair);
        pairToken = IERC20(config.pairToken);
        masterChef = IMasterChefV2(config.masterChef);
        rewardToken = IERC20(config.rewardToken);
        farmPid = config.farmPid;
        farmEnabled = config.farmEnabled;
        slippageBps = config.slippageBps;

        _assetUnit = 10 ** IERC20Metadata(config.asset).decimals();
        _pairTokenUnit = 10 ** IERC20Metadata(config.pairToken).decimals();
    }

    /// @inheritdoc IYieldAdapter
    function protocolId() external pure override returns (bytes32) {
        return PROTOCOL_ID;
    }

    // --------------------------------------------------------------------- //
    // Views                                                                 //
    // --------------------------------------------------------------------- //

    /// @notice LP tokens held by the adapter, staked plus unstaked.
    function lpBalance() public view returns (uint256) {
        uint256 unstaked = IERC20(address(pair)).balanceOf(address(this));
        if (!farmEnabled) return unstaked;
        (uint256 staked,) = masterChef.userInfo(farmPid, address(this));
        return unstaked + staked;
    }

    /// @notice Conservative value of one LP token, denominated in the vault asset.
    function lpPrice() public view returns (uint256) {
        uint256 supply = pair.totalSupply();
        if (supply == 0) return 0;

        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        bool assetIsToken0 = pair.token0() == asset;
        uint256 assetReserve = assetIsToken0 ? reserve0 : reserve1;
        uint256 otherReserve = assetIsToken0 ? reserve1 : reserve0;

        // Value the pair token 1:1 with the asset (stable pair) after decimal normalisation, then
        // take the weaker leg so the position can never be over-reported.
        uint256 otherInAsset = otherReserve.mulDiv(_assetUnit, _pairTokenUnit);
        uint256 weakLeg = assetReserve < otherInAsset ? assetReserve : otherInAsset;

        return (2 * weakLeg).mulDiv(1e18, supply);
    }

    /// @inheritdoc IYieldAdapter
    function totalAssets() public view override returns (uint256) {
        return IERC20(asset).balanceOf(address(this)) + lpBalance().mulDiv(lpPrice(), 1e18);
    }

    function rewardPath() external view returns (address[] memory) {
        return _rewardPath;
    }

    /// @notice Unclaimed CAKE rewards, in reward-token units.
    function pendingRewards() external view returns (uint256) {
        if (!farmEnabled) return 0;
        return masterChef.pendingCake(farmPid, address(this));
    }

    // --------------------------------------------------------------------- //
    // Vault-only actions                                                    //
    // --------------------------------------------------------------------- //

    /// @inheritdoc IYieldAdapter
    function deposit(uint256 amount) external override onlyVault returns (uint256 deployed) {
        uint256 balance = IERC20(asset).balanceOf(address(this));
        deployed = amount < balance ? amount : balance;
        if (deployed == 0) return 0;

        uint256 half = deployed / 2;
        uint256 received = _swap(asset, address(pairToken), half);
        uint256 assetSide = deployed - half;

        IERC20(asset).forceApprove(address(router), assetSide);
        pairToken.forceApprove(address(router), received);
        router.addLiquidity(
            asset,
            address(pairToken),
            assetSide,
            received,
            _minOut(assetSide),
            _minOut(received),
            address(this),
            block.timestamp
        );
        IERC20(asset).forceApprove(address(router), 0);
        pairToken.forceApprove(address(router), 0);

        _stakeAll();
    }

    /// @inheritdoc IYieldAdapter
    function withdraw(uint256 amount) external override onlyVault returns (uint256 withdrawn) {
        uint256 idle = IERC20(asset).balanceOf(address(this));
        if (idle < amount) {
            uint256 missing = amount - idle;
            uint256 price = lpPrice();
            if (price > 0) {
                uint256 lpNeeded = missing.mulDiv(1e18, price);
                uint256 held = lpBalance();
                _exitLp(lpNeeded < held ? lpNeeded : held);
            }
        }
        withdrawn = _sweepToVault();
    }

    /// @inheritdoc IYieldAdapter
    function withdrawAll() external override onlyVault returns (uint256 withdrawn) {
        _exitLp(lpBalance());
        if (farmEnabled) _claimAndSellRewards();
        withdrawn = _sweepToVault();
    }

    /// @inheritdoc IYieldAdapter
    function harvest() external override onlyVault returns (uint256 harvested) {
        if (farmEnabled) _claimAndSellRewards();
        harvested = _sweepToVault();
    }

    // --------------------------------------------------------------------- //
    // Internals                                                             //
    // --------------------------------------------------------------------- //

    function _minOut(uint256 amount) private view returns (uint256) {
        return amount.mulDiv(MAX_BPS - slippageBps, MAX_BPS);
    }

    function _swap(address tokenIn, address tokenOut, uint256 amountIn) private returns (uint256 received) {
        address[] memory path = new address[](2);
        path[0] = tokenIn;
        path[1] = tokenOut;
        return _swapPath(path, amountIn);
    }

    function _swapPath(address[] memory path, uint256 amountIn) private returns (uint256 received) {
        if (amountIn == 0) return 0;

        address tokenIn = path[0];
        address tokenOut = path[path.length - 1];

        uint256[] memory quote = router.getAmountsOut(amountIn, path);
        uint256 minOut = _minOut(quote[quote.length - 1]);

        uint256 before = IERC20(tokenOut).balanceOf(address(this));
        IERC20(tokenIn).forceApprove(address(router), amountIn);
        router.swapExactTokensForTokens(amountIn, minOut, path, address(this), block.timestamp);
        IERC20(tokenIn).forceApprove(address(router), 0);

        received = IERC20(tokenOut).balanceOf(address(this)) - before;
    }

    function _stakeAll() private {
        if (!farmEnabled) return;
        uint256 unstaked = IERC20(address(pair)).balanceOf(address(this));
        if (unstaked == 0) return;

        IERC20(address(pair)).forceApprove(address(masterChef), unstaked);
        masterChef.deposit(farmPid, unstaked);
    }

    /// @dev Unstakes and burns `lpAmount` LP, converting the pair-token leg back into the asset.
    function _exitLp(uint256 lpAmount) private {
        if (lpAmount == 0) return;

        uint256 unstaked = IERC20(address(pair)).balanceOf(address(this));
        if (farmEnabled && unstaked < lpAmount) {
            masterChef.withdraw(farmPid, lpAmount - unstaked);
        }

        uint256 available = IERC20(address(pair)).balanceOf(address(this));
        uint256 burnAmount = lpAmount < available ? lpAmount : available;
        if (burnAmount == 0) return;

        uint256 minValue = _minOut(burnAmount.mulDiv(lpPrice(), 1e18)) / 2;

        IERC20(address(pair)).forceApprove(address(router), burnAmount);
        router.removeLiquidity(asset, address(pairToken), burnAmount, minValue, 0, address(this), block.timestamp);
        IERC20(address(pair)).forceApprove(address(router), 0);

        uint256 pairBalance = pairToken.balanceOf(address(this));
        if (pairBalance > 0) _swap(address(pairToken), asset, pairBalance);
    }

    function _claimAndSellRewards() private {
        masterChef.deposit(farmPid, 0);
        uint256 rewards = rewardToken.balanceOf(address(this));
        if (rewards > 0) _swapPath(_rewardPath, rewards);
    }
}
