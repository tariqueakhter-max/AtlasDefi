// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import {AtlasVault} from "../src/AtlasVault.sol";
import {BaseYieldAdapter} from "../src/adapters/BaseYieldAdapter.sol";
import {VenusSupplyAdapter} from "../src/adapters/VenusSupplyAdapter.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockVToken} from "./mocks/MockVToken.sol";

contract VenusSupplyAdapterTest is Test {
    MockERC20 internal usdt;
    MockVToken internal vToken;
    AtlasVault internal vault;
    VenusSupplyAdapter internal adapter;

    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal strategist = makeAddr("strategist");
    address internal guardian = makeAddr("guardian");
    address internal alice = makeAddr("alice");

    function setUp() public {
        usdt = new MockERC20("Tether USD", "USDT", 18);
        vToken = new MockVToken(address(usdt));
        vault = new AtlasVault(
            IERC20(address(usdt)),
            "AtlasDefi Guard USDT",
            "aGUSDT",
            "guard",
            admin,
            owner,
            1_000,
            1_000_000e18,
            100_000e18
        );
        adapter = new VenusSupplyAdapter(address(usdt), address(vault), address(vToken));

        vm.startPrank(admin);
        vault.grantRole(vault.STRATEGIST_ROLE(), strategist);
        vault.grantRole(vault.GUARDIAN_ROLE(), guardian);
        vault.setAdapter(address(adapter), true, 10_000, type(uint256).max);
        vm.stopPrank();

        usdt.mint(alice, 100_000e18);
        vm.prank(alice);
        usdt.approve(address(vault), type(uint256).max);
    }

    function _depositAndAllocate(uint256 amount) internal {
        vm.prank(alice);
        vault.deposit(amount, alice);
        vm.prank(strategist);
        vault.allocate(address(adapter), amount);
    }

    function test_constructor_rejectsUnderlyingMismatch() public {
        MockERC20 other = new MockERC20("Other", "OTH", 18);
        MockVToken otherMarket = new MockVToken(address(other));

        vm.expectRevert(VenusSupplyAdapter.UnderlyingMismatch.selector);
        new VenusSupplyAdapter(address(usdt), address(vault), address(otherMarket));
    }

    function test_constructor_rejectsZeroMarket() public {
        vm.expectRevert(BaseYieldAdapter.ZeroAddress.selector);
        new VenusSupplyAdapter(address(usdt), address(vault), address(0));
    }

    function test_deposit_suppliesUnderlyingAndMintsVTokens() public {
        _depositAndAllocate(10_000e18);

        assertEq(usdt.balanceOf(address(vToken)), 10_000e18);
        assertEq(usdt.balanceOf(address(adapter)), 0);
        assertEq(adapter.totalAssets(), 10_000e18);
        assertEq(vault.totalAssets(), 10_000e18);
    }

    function test_deposit_onlyVaultCanCall() public {
        usdt.mint(address(adapter), 1e18);
        vm.expectRevert(BaseYieldAdapter.OnlyVault.selector);
        adapter.deposit(1e18);
    }

    function test_totalAssets_growsWithTheExchangeRate() public {
        _depositAndAllocate(10_000e18);

        vToken.accrue(500); // +5% supply interest
        assertEq(adapter.totalAssets(), 10_500e18);
        assertEq(vault.totalAssets(), 10_500e18);
    }

    function test_deposit_revertsWhenVenusRejectsTheMint() public {
        vm.prank(alice);
        vault.deposit(10_000e18, alice);
        vToken.setMintError(9);

        vm.expectRevert(abi.encodeWithSelector(VenusSupplyAdapter.MintFailed.selector, 9));
        vm.prank(strategist);
        vault.allocate(address(adapter), 10_000e18);
    }

    function test_withdraw_redeemsOnlyWhatIsNeeded() public {
        _depositAndAllocate(10_000e18);

        vm.prank(alice);
        vault.withdraw(4_000e18, alice, alice);

        assertEq(usdt.balanceOf(alice), 90_000e18 + 4_000e18);
        assertApproxEqAbs(adapter.totalAssets(), 6_000e18, 1);
        assertGt(vToken.balanceOf(address(adapter)), 0);
    }

    function test_withdraw_deliversAccruedInterestToTheHolder() public {
        _depositAndAllocate(10_000e18);
        vToken.accrue(500);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(shares, alice, alice);

        // 500 profit, 10% of which goes to the owner wallet.
        assertApproxEqAbs(usdt.balanceOf(owner), 50e18, 1e12);
        assertApproxEqAbs(usdt.balanceOf(alice), 90_000e18 + 10_450e18, 1e12);
    }

    function test_withdraw_revertsWhenVenusIsIlliquid() public {
        _depositAndAllocate(10_000e18);
        vToken.setIlliquid(true);

        vm.expectRevert(abi.encodeWithSelector(VenusSupplyAdapter.RedeemFailed.selector, 1));
        vm.prank(alice);
        vault.withdraw(1_000e18, alice, alice);
    }

    function test_emergencyExit_pullsTheWholePositionBackToTheVault() public {
        _depositAndAllocate(10_000e18);
        vToken.accrue(200);

        vm.prank(guardian);
        uint256 recovered = vault.emergencyExit();

        assertApproxEqAbs(recovered, 10_200e18, 1);
        assertEq(vToken.balanceOf(address(adapter)), 0);
        assertEq(adapter.totalAssets(), 0);
        assertApproxEqAbs(vault.idleAssets(), 10_200e18, 1);
        assertTrue(vault.paused());
    }

    function test_harvest_sweepsStrayUnderlyingBackToTheVault() public {
        _depositAndAllocate(10_000e18);
        usdt.mint(address(adapter), 25e18); // an airdrop or a rounding leftover

        vm.prank(strategist);
        uint256 gross = vault.harvest(address(adapter));

        assertEq(gross, 25e18);
        assertEq(usdt.balanceOf(address(adapter)), 0);
        assertEq(vault.idleAssets(), 25e18);
    }

    function test_deallocate_returnsAssetsToTheVault() public {
        _depositAndAllocate(10_000e18);

        vm.prank(strategist);
        vault.deallocate(address(adapter), 3_000e18);

        assertEq(vault.idleAssets(), 3_000e18);
        assertApproxEqAbs(adapter.totalAssets(), 7_000e18, 1);
    }
}
