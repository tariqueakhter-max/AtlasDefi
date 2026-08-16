// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {IAccessControl} from "openzeppelin-contracts/contracts/access/IAccessControl.sol";
import {ERC4626} from "openzeppelin-contracts/contracts/token/ERC20/extensions/ERC4626.sol";

import {AtlasVault} from "../src/AtlasVault.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockAdapter} from "./mocks/MockAdapter.sol";
import {BaseYieldAdapter} from "../src/adapters/BaseYieldAdapter.sol";

contract AtlasVaultTest is Test {
    MockERC20 internal usdt;
    AtlasVault internal vault;
    MockAdapter internal adapter;
    MockAdapter internal secondAdapter;

    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal strategist = makeAddr("strategist");
    address internal guardian = makeAddr("guardian");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    uint256 internal constant CAP = 1_000_000e18;
    uint256 internal constant PER_TX = 100_000e18;

    function setUp() public {
        usdt = new MockERC20("Tether USD", "USDT", 18);
        vault = new AtlasVault(
            IERC20(address(usdt)), "AtlasDefi Guard USDT", "aGUSDT", "guard", admin, owner, 1_000, CAP, PER_TX
        );

        adapter = new MockAdapter(address(usdt), address(vault));
        secondAdapter = new MockAdapter(address(usdt), address(vault));

        vm.startPrank(admin);
        vault.grantRole(vault.STRATEGIST_ROLE(), strategist);
        vault.grantRole(vault.GUARDIAN_ROLE(), guardian);
        vault.setAdapter(address(adapter), true, 6_000, type(uint256).max);
        vault.setAdapter(address(secondAdapter), true, 6_000, type(uint256).max);
        vm.stopPrank();

        _fund(alice, 500_000e18);
        _fund(bob, 500_000e18);
    }

    function _fund(address user, uint256 amount) internal {
        usdt.mint(user, amount);
        vm.prank(user);
        usdt.approve(address(vault), type(uint256).max);
    }

    function _deposit(address user, uint256 amount) internal returns (uint256 shares) {
        vm.prank(user);
        shares = vault.deposit(amount, user);
    }

    // ------------------------------------------------------------------ //
    // Deposits and caps                                                  //
    // ------------------------------------------------------------------ //

    function test_deposit_mintsSharesAndRecordsCostBasis() public {
        uint256 shares = _deposit(alice, 1_000e18);

        assertEq(vault.balanceOf(alice), shares);
        assertEq(vault.totalAssets(), 1_000e18);
        assertEq(vault.costBasis(alice), 1_000e18);
    }

    function test_deposit_revertsAbovePerTxCap() public {
        vm.expectRevert(abi.encodeWithSelector(ERC4626.ERC4626ExceededMaxDeposit.selector, alice, PER_TX + 1, PER_TX));
        vm.prank(alice);
        vault.deposit(PER_TX + 1, alice);
    }

    function test_maxDeposit_shrinksWithRemainingCapRoom() public {
        vm.prank(admin);
        vault.setDepositCap(1_500e18, PER_TX);

        _deposit(alice, 1_000e18);
        assertEq(vault.maxDeposit(alice), 500e18);
    }

    function test_maxDeposit_isZeroWhenPaused() public {
        vm.prank(guardian);
        vault.pause();
        assertEq(vault.maxDeposit(alice), 0);

        vm.expectRevert(abi.encodeWithSelector(ERC4626.ERC4626ExceededMaxDeposit.selector, alice, 1e18, 0));
        vm.prank(alice);
        vault.deposit(1e18, alice);
    }

    function test_deposit_revertsOnZeroAmount() public {
        vm.expectRevert(AtlasVault.ZeroAmount.selector);
        vm.prank(alice);
        vault.deposit(0, alice);
    }

    // ------------------------------------------------------------------ //
    // Allocation                                                         //
    // ------------------------------------------------------------------ //

    function test_allocate_movesIdleAssetsAndPreservesTotalAssets() public {
        _deposit(alice, 10_000e18);

        vm.prank(strategist);
        vault.allocate(address(adapter), 6_000e18);

        assertEq(vault.idleAssets(), 4_000e18);
        assertEq(adapter.totalAssets(), 6_000e18);
        assertEq(vault.totalAssets(), 10_000e18);
    }

    function test_allocate_respectsPerAdapterBpsCap() public {
        _deposit(alice, 10_000e18);

        vm.expectRevert(
            abi.encodeWithSelector(AtlasVault.AllocationCapExceeded.selector, address(adapter), 6_001e18, 6_000e18)
        );
        vm.prank(strategist);
        vault.allocate(address(adapter), 6_001e18);
    }

    function test_allocate_respectsAbsoluteCap() public {
        vm.prank(admin);
        vault.setAdapter(address(adapter), true, 10_000, 1_000e18);
        _deposit(alice, 10_000e18);

        assertEq(vault.availableAllocation(address(adapter)), 1_000e18);

        vm.prank(strategist);
        vault.allocate(address(adapter), 1_000e18);
        assertEq(vault.availableAllocation(address(adapter)), 0);
    }

    function test_allocate_revertsForUnknownAdapter() public {
        MockAdapter rogue = new MockAdapter(address(usdt), address(vault));
        _deposit(alice, 1_000e18);

        vm.expectRevert(abi.encodeWithSelector(AtlasVault.AdapterNotEnabled.selector, address(rogue)));
        vm.prank(strategist);
        vault.allocate(address(rogue), 100e18);
    }

    function test_allocate_revertsForDisabledAdapter() public {
        _deposit(alice, 1_000e18);
        vm.prank(admin);
        vault.setAdapter(address(adapter), false, 6_000, type(uint256).max);

        vm.expectRevert(abi.encodeWithSelector(AtlasVault.AdapterNotEnabled.selector, address(adapter)));
        vm.prank(strategist);
        vault.allocate(address(adapter), 100e18);
    }

    function test_allocate_isStrategistOnly() public {
        _deposit(alice, 1_000e18);

        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, alice, vault.STRATEGIST_ROLE()
            )
        );
        vm.prank(alice);
        vault.allocate(address(adapter), 100e18);
    }

    // ------------------------------------------------------------------ //
    // Withdrawals                                                        //
    // ------------------------------------------------------------------ //

    function test_withdraw_pullsLiquidityFromAdaptersOnDemand() public {
        _deposit(alice, 10_000e18);
        vm.prank(strategist);
        vault.allocate(address(adapter), 6_000e18);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(shares, alice, alice);

        assertEq(usdt.balanceOf(alice), 500_000e18);
        assertEq(vault.totalSupply(), 0);
        assertEq(adapter.totalAssets(), 0);
    }

    function test_withdraw_worksWhilePaused() public {
        _deposit(alice, 10_000e18);
        vm.prank(strategist);
        vault.allocate(address(adapter), 5_000e18);

        vm.prank(guardian);
        vault.pause();

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 assets = vault.redeem(shares, alice, alice);
        assertEq(assets, 10_000e18);
    }

    function test_withdraw_spansMultipleAdapters() public {
        _deposit(alice, 10_000e18);
        vm.startPrank(strategist);
        vault.allocate(address(adapter), 5_000e18);
        vault.allocate(address(secondAdapter), 5_000e18);
        vm.stopPrank();

        vm.prank(alice);
        vault.withdraw(9_000e18, alice, alice);

        assertEq(usdt.balanceOf(alice), 499_000e18);
        assertEq(vault.totalAssets(), 1_000e18);
    }

    function test_withdraw_revertsWhenVenueLiquidityIsLocked() public {
        _deposit(alice, 10_000e18);
        vm.prank(strategist);
        vault.allocate(address(adapter), 6_000e18);
        adapter.setLockedAssets(6_000e18);

        vm.expectRevert(abi.encodeWithSelector(AtlasVault.InsufficientLiquidity.selector, 8_000e18, 4_000e18));
        vm.prank(alice);
        vault.withdraw(8_000e18, alice, alice);
    }

    // ------------------------------------------------------------------ //
    // Profit fee                                                         //
    // ------------------------------------------------------------------ //

    function test_exit_chargesTenPercentOfProfitToOwnerWallet() public {
        _deposit(alice, 10_000e18);

        // Vault earns 1_000 USDT: alice's 10_000 is now worth 11_000.
        usdt.mint(address(vault), 1_000e18);

        (uint256 gross, uint256 profit, uint256 fee, uint256 net) = vault.previewExit(alice, vault.balanceOf(alice));
        assertApproxEqAbs(gross, 11_000e18, 1);
        assertApproxEqAbs(profit, 1_000e18, 1);
        assertApproxEqAbs(fee, 100e18, 1);
        assertApproxEqAbs(net, 10_900e18, 1);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(shares, alice, alice);

        assertApproxEqAbs(usdt.balanceOf(owner), 100e18, 1);
        assertApproxEqAbs(usdt.balanceOf(alice), 500_000e18 + 900e18, 1);
    }

    function test_exit_chargesNoFeeWithoutProfit() public {
        _deposit(alice, 10_000e18);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(shares, alice, alice);

        assertEq(usdt.balanceOf(owner), 0);
        assertEq(usdt.balanceOf(alice), 500_000e18);
    }

    function test_exit_chargesNoFeeAtALoss() public {
        _deposit(alice, 10_000e18);
        vm.prank(strategist);
        vault.allocate(address(adapter), 6_000e18);
        adapter.simulateLoss(2_000e18);

        (,, uint256 fee, uint256 net) = vault.previewExit(alice, vault.balanceOf(alice));
        assertEq(fee, 0);
        assertEq(net, 8_000e18);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(shares, alice, alice);
        assertEq(usdt.balanceOf(owner), 0);
    }

    function test_exit_chargesFeeOnlyOnTheProfitPortionOfAPartialExit() public {
        _deposit(alice, 10_000e18);
        usdt.mint(address(vault), 1_000e18);

        uint256 half = vault.balanceOf(alice) / 2;
        vm.prank(alice);
        vault.redeem(half, alice, alice);

        // Half the position: 500 profit, 50 fee.
        assertApproxEqAbs(usdt.balanceOf(owner), 50e18, 1);
        assertEq(vault.costBasis(alice), 5_000e18);
    }

    function test_costBasis_followsSharesOnTransfer() public {
        _deposit(alice, 10_000e18);
        usdt.mint(address(vault), 1_000e18);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.transfer(bob, shares);

        assertEq(vault.costBasis(alice), 0);
        assertEq(vault.costBasis(bob), 10_000e18);

        uint256 bobShares = vault.balanceOf(bob);
        vm.prank(bob);
        vault.redeem(bobShares, bob, bob);
        assertApproxEqAbs(usdt.balanceOf(owner), 100e18, 1);
    }

    function test_averageCostBasis_acrossMultipleDeposits() public {
        _deposit(alice, 10_000e18);
        usdt.mint(address(vault), 10_000e18); // share price doubles
        _deposit(alice, 10_000e18);

        assertEq(vault.costBasis(alice), 20_000e18);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(shares, alice, alice);

        // Alice is up 10_000 in total, so the owner takes 1_000.
        assertApproxEqAbs(usdt.balanceOf(owner), 1_000e18, 1);
    }

    function test_setProfitFee_isCappedAtTwentyPercent() public {
        vm.expectRevert(abi.encodeWithSelector(AtlasVault.FeeTooHigh.selector, 2_001, 2_000));
        vm.prank(admin);
        vault.setProfitFee(2_001, owner);
    }

    function test_setProfitFee_isAdminOnly() public {
        vm.expectRevert(
            abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, strategist, bytes32(0))
        );
        vm.prank(strategist);
        vault.setProfitFee(500, strategist);
    }

    // ------------------------------------------------------------------ //
    // Harvest                                                            //
    // ------------------------------------------------------------------ //

    function test_harvest_liftsSharePriceWithoutTakingAFee() public {
        _deposit(alice, 10_000e18);
        vm.prank(strategist);
        vault.allocate(address(adapter), 6_000e18);
        adapter.setPendingYield(500e18);

        vm.prank(strategist);
        uint256 gross = vault.harvest(address(adapter));

        assertEq(gross, 500e18);
        assertEq(usdt.balanceOf(owner), 0);
        assertEq(vault.totalAssets(), 10_500e18);
    }

    // ------------------------------------------------------------------ //
    // Guardian                                                           //
    // ------------------------------------------------------------------ //

    function test_emergencyExit_recallsEveryAdapterAndPauses() public {
        _deposit(alice, 10_000e18);
        vm.startPrank(strategist);
        vault.allocate(address(adapter), 5_000e18);
        vault.allocate(address(secondAdapter), 5_000e18);
        vm.stopPrank();

        vm.prank(guardian);
        uint256 recovered = vault.emergencyExit();

        assertEq(recovered, 10_000e18);
        assertEq(vault.idleAssets(), 10_000e18);
        assertTrue(vault.paused());
    }

    function test_emergencyExit_isGuardianOnly() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, alice, vault.GUARDIAN_ROLE()
            )
        );
        vm.prank(alice);
        vault.emergencyExit();
    }

    function test_guardianCannotMoveFundsOut() public {
        _deposit(alice, 10_000e18);

        // The guardian has no function that transfers the asset anywhere but the vault itself.
        vm.prank(guardian);
        vault.emergencyExit();
        assertEq(usdt.balanceOf(guardian), 0);
    }

    // ------------------------------------------------------------------ //
    // Adapter registry                                                   //
    // ------------------------------------------------------------------ //

    function test_setAdapter_rejectsAssetMismatch() public {
        MockERC20 other = new MockERC20("Other", "OTH", 18);
        MockAdapter wrongAsset = new MockAdapter(address(other), address(vault));

        vm.expectRevert(abi.encodeWithSelector(AtlasVault.AdapterAssetMismatch.selector, address(wrongAsset)));
        vm.prank(admin);
        vault.setAdapter(address(wrongAsset), true, 1_000, type(uint256).max);
    }

    function test_setAdapter_rejectsForeignVault() public {
        MockAdapter foreign = new MockAdapter(address(usdt), address(this));

        vm.expectRevert(abi.encodeWithSelector(AtlasVault.AdapterVaultMismatch.selector, address(foreign)));
        vm.prank(admin);
        vault.setAdapter(address(foreign), true, 1_000, type(uint256).max);
    }

    function test_setAdapter_isAdminOnly() public {
        vm.expectRevert(
            abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, strategist, bytes32(0))
        );
        vm.prank(strategist);
        vault.setAdapter(address(adapter), true, 1_000, type(uint256).max);
    }

    function test_removeAdapter_requiresAnEmptyPosition() public {
        _deposit(alice, 1_000e18);
        vm.prank(strategist);
        vault.allocate(address(adapter), 500e18);

        vm.expectRevert(abi.encodeWithSelector(AtlasVault.AdapterStillFunded.selector, address(adapter)));
        vm.prank(admin);
        vault.removeAdapter(address(adapter));

        vm.prank(strategist);
        vault.deallocate(address(adapter), 500e18);

        vm.prank(admin);
        vault.removeAdapter(address(adapter));
        assertEq(vault.adapterCount(), 1);
    }

    function test_adapterOnlyAcceptsCallsFromItsVault() public {
        vm.expectRevert(BaseYieldAdapter.OnlyVault.selector);
        adapter.withdrawAll();
    }

    // ------------------------------------------------------------------ //
    // Fuzz                                                               //
    // ------------------------------------------------------------------ //

    function testFuzz_depositThenFullExitNeverReturnsMoreThanDeposited(uint256 amount) public {
        amount = bound(amount, 1e6, PER_TX);
        _deposit(alice, amount);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 assets = vault.redeem(shares, alice, alice);
        assertLe(assets, amount);
    }

    function testFuzz_profitFeeIsExactlyTenPercentOfProfit(uint256 principal, uint256 gain) public {
        principal = bound(principal, 1e18, PER_TX);
        gain = bound(gain, 1e18, PER_TX);

        _deposit(alice, principal);
        usdt.mint(address(vault), gain);

        uint256 ownerBefore = usdt.balanceOf(owner);
        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 net = vault.redeem(shares, alice, alice);
        uint256 fee = usdt.balanceOf(owner) - ownerBefore;

        // Rounding always favours the vault: dust stays with the remaining depositors.
        assertApproxEqRel(fee, gain / 10, 1e14);
        assertLe(net + fee, principal + gain);
        assertApproxEqRel(net + fee, principal + gain, 1e14);
    }
}
