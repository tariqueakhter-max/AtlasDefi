// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import {AtlasVault} from "../src/AtlasVault.sol";
import {BaseYieldAdapter} from "../src/adapters/BaseYieldAdapter.sol";
import {PancakeV2LPAdapter} from "../src/adapters/PancakeV2LPAdapter.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPancakePair, MockPancakeRouter, MockMasterChef} from "./mocks/MockPancake.sol";

contract PancakeV2LPAdapterTest is Test {
    MockERC20 internal usdt;
    MockERC20 internal usdc;
    MockERC20 internal cake;
    MockPancakePair internal pair;
    MockPancakeRouter internal router;
    MockMasterChef internal farm;
    AtlasVault internal vault;
    PancakeV2LPAdapter internal adapter;

    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal strategist = makeAddr("strategist");
    address internal guardian = makeAddr("guardian");
    address internal alice = makeAddr("alice");
    address internal lpHolder = makeAddr("lpHolder");

    uint256 internal constant SLIPPAGE_BPS = 100;

    function setUp() public {
        usdt = new MockERC20("Tether USD", "USDT", 18);
        usdc = new MockERC20("USD Coin", "USDC", 18);
        cake = new MockERC20("PancakeSwap Token", "CAKE", 18);

        pair = new MockPancakePair(address(usdt), address(usdc));
        router = new MockPancakeRouter(pair);
        farm = new MockMasterChef(address(pair), cake);

        // Seed a deep, balanced stable pool, plus CAKE reserves so rewards can be sold.
        usdt.mint(address(pair), 1_000_000e18);
        usdc.mint(address(pair), 1_000_000e18);
        cake.mint(address(pair), 500_000e18);
        pair.mintTo(lpHolder, 1_000_000e18, 1_000_000e18);

        vault = new AtlasVault(
            IERC20(address(usdt)),
            "AtlasDefi Balance USDT",
            "aBUSDT",
            "balance",
            admin,
            owner,
            1_000,
            1_000_000e18,
            100_000e18
        );
        adapter = new PancakeV2LPAdapter(_config(true));

        vm.startPrank(admin);
        vault.grantRole(vault.STRATEGIST_ROLE(), strategist);
        vault.grantRole(vault.GUARDIAN_ROLE(), guardian);
        vault.setAdapter(address(adapter), true, 10_000, type(uint256).max);
        vm.stopPrank();

        usdt.mint(alice, 100_000e18);
        vm.prank(alice);
        usdt.approve(address(vault), type(uint256).max);
    }

    function _rewardPath() internal view returns (address[] memory path) {
        path = new address[](2);
        path[0] = address(cake);
        path[1] = address(usdt);
    }

    function _config(bool farmEnabled) internal view returns (PancakeV2LPAdapter.Config memory) {
        return PancakeV2LPAdapter.Config({
            asset: address(usdt),
            vault: address(vault),
            router: address(router),
            pair: address(pair),
            pairToken: address(usdc),
            masterChef: address(farm),
            rewardToken: address(cake),
            farmPid: 0,
            farmEnabled: farmEnabled,
            slippageBps: SLIPPAGE_BPS,
            rewardPath: farmEnabled ? _rewardPath() : new address[](0)
        });
    }

    function _depositAndAllocate(uint256 amount) internal {
        vm.prank(alice);
        vault.deposit(amount, alice);
        vm.prank(strategist);
        vault.allocate(address(adapter), amount);
    }

    // ------------------------------------------------------------------ //
    // Configuration                                                      //
    // ------------------------------------------------------------------ //

    function test_constructor_rejectsAPairThatDoesNotHoldTheAsset() public {
        MockERC20 dai = new MockERC20("DAI", "DAI", 18);
        MockPancakePair foreignPair = new MockPancakePair(address(usdc), address(dai));

        PancakeV2LPAdapter.Config memory config = _config(false);
        config.pair = address(foreignPair);
        vm.expectRevert(PancakeV2LPAdapter.PairTokenMismatch.selector);
        new PancakeV2LPAdapter(config);
    }

    function test_constructor_rejectsAMislabelledPairToken() public {
        MockERC20 dai = new MockERC20("DAI", "DAI", 18);

        PancakeV2LPAdapter.Config memory config = _config(false);
        config.pairToken = address(dai);
        vm.expectRevert(PancakeV2LPAdapter.PairTokenMismatch.selector);
        new PancakeV2LPAdapter(config);
    }

    function test_constructor_rejectsSlippageAboveTheHardCap() public {
        PancakeV2LPAdapter.Config memory config = _config(false);
        config.slippageBps = 301;
        vm.expectRevert(abi.encodeWithSelector(PancakeV2LPAdapter.SlippageTooHigh.selector, 301, 300));
        new PancakeV2LPAdapter(config);
    }

    function test_constructor_rejectsAFarmPointingAtAnotherLpToken() public {
        MockPancakePair otherPair = new MockPancakePair(address(usdt), address(usdc));
        MockMasterChef otherFarm = new MockMasterChef(address(otherPair), cake);

        PancakeV2LPAdapter.Config memory config = _config(true);
        config.masterChef = address(otherFarm);
        vm.expectRevert(PancakeV2LPAdapter.FarmLpMismatch.selector);
        new PancakeV2LPAdapter(config);
    }

    function test_constructor_rejectsARewardPathThatDoesNotEndInTheAsset() public {
        address[] memory badPath = new address[](2);
        badPath[0] = address(cake);
        badPath[1] = address(usdc);

        PancakeV2LPAdapter.Config memory config = _config(true);
        config.rewardPath = badPath;
        vm.expectRevert(PancakeV2LPAdapter.InvalidRewardPath.selector);
        new PancakeV2LPAdapter(config);
    }

    function test_rewardPath_isImmutableAndReadable() public view {
        address[] memory path = adapter.rewardPath();
        assertEq(path.length, 2);
        assertEq(path[0], address(cake));
        assertEq(path[1], address(usdt));
    }

    // ------------------------------------------------------------------ //
    // Deposit and valuation                                              //
    // ------------------------------------------------------------------ //

    function test_deposit_addsLiquidityAndStakesTheLpInTheFarm() public {
        _depositAndAllocate(10_000e18);

        (uint256 staked,) = farm.userInfo(0, address(adapter));
        assertGt(staked, 0);
        assertEq(IERC20(address(pair)).balanceOf(address(adapter)), 0, "LP should not sit idle");
        assertEq(adapter.lpBalance(), staked);
        // Entry costs the 0.25% pool fee on one leg, and the weaker-leg pricing under-reports the
        // slight imbalance the deposit leaves behind, so the position always marks a touch low.
        assertApproxEqRel(adapter.totalAssets(), 10_000e18, 0.02e18);
        assertLe(adapter.totalAssets(), 10_000e18);
    }

    function test_deposit_onlyVaultCanCall() public {
        usdt.mint(address(adapter), 1e18);
        vm.expectRevert(BaseYieldAdapter.OnlyVault.selector);
        adapter.deposit(1e18);
    }

    function test_lpPrice_isNotInflatedByASkewedPool() public {
        _depositAndAllocate(10_000e18);
        uint256 valueBefore = adapter.totalAssets();

        // Dump the asset leg into the pool: the weaker leg is now USDC, so the reported value
        // cannot rise above the honest one.
        usdt.mint(address(pair), 500_000e18);

        assertLe(adapter.totalAssets(), valueBefore + 1);
    }

    // ------------------------------------------------------------------ //
    // Harvest                                                            //
    // ------------------------------------------------------------------ //

    function test_harvest_sellsFarmRewardsIntoTheVaultAsset() public {
        _depositAndAllocate(10_000e18);
        farm.setPending(address(adapter), 100e18);
        assertEq(adapter.pendingRewards(), 100e18);

        vm.prank(strategist);
        uint256 gross = vault.harvest(address(adapter));

        assertGt(gross, 0);
        assertEq(cake.balanceOf(address(adapter)), 0);
        assertEq(vault.idleAssets(), gross);
        assertEq(adapter.pendingRewards(), 0);
    }

    function test_harvest_isANoOpWithoutRewards() public {
        _depositAndAllocate(10_000e18);

        vm.prank(strategist);
        assertEq(vault.harvest(address(adapter)), 0);
    }

    // ------------------------------------------------------------------ //
    // Exit paths                                                         //
    // ------------------------------------------------------------------ //

    function test_withdraw_unstakesAndUnwindsOnlyPartOfThePosition() public {
        _depositAndAllocate(10_000e18);
        uint256 lpBefore = adapter.lpBalance();

        vm.prank(strategist);
        vault.deallocate(address(adapter), 4_000e18);

        assertApproxEqRel(vault.idleAssets(), 4_000e18, 0.01e18);
        assertLt(adapter.lpBalance(), lpBefore);
        assertGt(adapter.lpBalance(), 0);
    }

    function test_emergencyExit_unwindsEverythingBackToTheVault() public {
        _depositAndAllocate(10_000e18);
        farm.setPending(address(adapter), 50e18);

        vm.prank(guardian);
        uint256 recovered = vault.emergencyExit();

        assertApproxEqRel(recovered, 10_000e18, 0.02e18);
        assertEq(adapter.lpBalance(), 0);
        assertEq(adapter.totalAssets(), 0);
        assertEq(usdc.balanceOf(address(adapter)), 0);
        assertTrue(vault.paused());
    }

    function test_holderCanRedeemThroughTheLpVenue() public {
        _depositAndAllocate(10_000e18);
        uint256 shares = vault.balanceOf(alice);

        vm.prank(alice);
        uint256 net = vault.redeem(shares, alice, alice);

        // Entry/exit swap fees mean this position is slightly down, so the owner takes no fee.
        assertEq(usdt.balanceOf(owner), 0);
        assertApproxEqRel(net, 10_000e18, 0.02e18);
        assertLe(net, 10_000e18);
    }

    function test_unfarmedAdapterKeepsLpUnstaked() public {
        PancakeV2LPAdapter plain = new PancakeV2LPAdapter(_config(false));
        vm.prank(admin);
        vault.setAdapter(address(plain), true, 10_000, type(uint256).max);

        vm.prank(alice);
        vault.deposit(10_000e18, alice);
        vm.prank(strategist);
        vault.allocate(address(plain), 10_000e18);

        assertGt(IERC20(address(pair)).balanceOf(address(plain)), 0);
        assertEq(plain.pendingRewards(), 0);
        assertApproxEqRel(plain.totalAssets(), 10_000e18, 0.02e18);
    }
}
