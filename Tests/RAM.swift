//
//  RAM.swift
//  Tests
//
//  Created by Serhiy Mytrovtsiy on 16/04/2022.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2022 Serhiy Mytrovtsiy. All rights reserved.
//

import XCTest
import RAM
@testable import Kit

class RAM: XCTestCase {
    func testProcessReader_parseProcess() throws {
        var process = ProcessReader.parseProcess("3127  lldb-rpc-server  611M")
        XCTAssertEqual(process.pid, 3127)
        XCTAssertEqual(process.name, "lldb-rpc-server")
        XCTAssertEqual(process.usage, 611 * Double(1000 * 1000))
        
        process = ProcessReader.parseProcess("257   WindowServer     210M")
        XCTAssertEqual(process.pid, 257)
        XCTAssertEqual(process.name, "WindowServer")
        XCTAssertEqual(process.usage, 210 * Double(1000 * 1000))
        
        process = ProcessReader.parseProcess("7752  phpstorm         1819M")
        XCTAssertEqual(process.pid, 7752)
        XCTAssertEqual(process.name, "phpstorm")
        XCTAssertEqual(process.usage, 1819.0 / 1024 * 1000 * Double(1000 * 1000))
        
        process = ProcessReader.parseProcess("359   NotificationCent 62M")
        XCTAssertEqual(process.pid, 359)
        XCTAssertEqual(process.name, "NotificationCent")
        XCTAssertEqual(process.usage, 62 * Double(1000 * 1000))
        
        process = ProcessReader.parseProcess("623    SafariCloudHisto 1608K")
        XCTAssertEqual(process.pid, 623)
        XCTAssertEqual(process.name, "SafariCloudHisto")
        XCTAssertEqual(process.usage, (1608/1024) * Double(1000 * 1000))
        
        process = ProcessReader.parseProcess("174    WindowServer     1442M+ ")
        XCTAssertEqual(process.pid, 174)
        XCTAssertEqual(process.name, "WindowServer")
        XCTAssertEqual(process.usage, 1442 * Double(1000 * 1000))
        
        process = ProcessReader.parseProcess("329    Finder           488M+ ")
        XCTAssertEqual(process.pid, 329)
        XCTAssertEqual(process.name, "Finder")
        XCTAssertEqual(process.usage, 488 * Double(1000 * 1000))
        
        process = ProcessReader.parseProcess("7163* AutoCAD LT 2023  11G  ")
        XCTAssertEqual(process.pid, 7163)
        XCTAssertEqual(process.name, "AutoCAD LT 2023")
        XCTAssertEqual(process.usage, 11 * Double(1024 * 1000 * 1000))
    }
    
    func testKernelTask() throws {
        var process = ProcessReader.parseProcess("0      kernel_task      270M ")
        XCTAssertEqual(process.pid, 0)
        XCTAssertEqual(process.name, "kernel_task")
        XCTAssertEqual(process.usage, 270 * Double(1000 * 1000))
        
        process = ProcessReader.parseProcess("0     kernel_task      280M")
        XCTAssertEqual(process.pid, 0)
        XCTAssertEqual(process.name, "kernel_task")
        XCTAssertEqual(process.usage, 280 * Double(1000 * 1000))
    }
    
    func testSizes() throws {
        var process = ProcessReader.parseProcess("0  com.apple.Virtua 8463M")
        XCTAssertEqual(process.pid, 0)
        XCTAssertEqual(process.name, "com.apple.Virtua")
        XCTAssertEqual(process.usage, 8463.0 / 1024 * 1000 * 1000 * 1000)
        
        process = ProcessReader.parseProcess("0  Safari           658M")
        XCTAssertEqual(process.pid, 0)
        XCTAssertEqual(process.name, "Safari")
        XCTAssertEqual(process.usage, 658 * Double(1000 * 1000))
    }
}

// MARK: - Repeater lifecycle tests
//
// Regression tests for a libdispatch API-misuse bug in Kit/plugins/Repeater.swift:
// a Repeater that is released while its DispatchSourceTimer is still suspended
// (never started, or started then paused) crashes the process with
// "BUG IN CLIENT OF LIBDISPATCH: Over-release of a suspended object" because
// libdispatch requires a suspended source to be resumed before release, and
// Repeater.deinit called cancel() + start() which (per dispatch_source semantics)
// does NOT decrement the suspend count on a cancelled source.

class RepeaterTests: XCTestCase {
    func testDeinit_repeaterNeverStarted_doesNotCrash() {
        // A Repeater that is constructed but never started is in .paused state
        // with a suspended underlying timer. Releasing it must not crash.
        autoreleasepool {
            _ = Repeater(seconds: 1, callback: {})
        }
        XCTAssertTrue(true, "Process survived release of never-started Repeater")
    }

    func testDeinit_repeaterPausedAfterStart_doesNotCrash() {
        // A Repeater that has been started and then paused is back in .paused
        // state with a suspended timer. Releasing it must not crash.
        autoreleasepool {
            let r = Repeater(seconds: 1, callback: {})
            r.start()
            r.pause()
        }
        XCTAssertTrue(true, "Process survived release of started-then-paused Repeater")
    }

    func testDeinit_repeaterRunning_doesNotCrash() {
        // Baseline: a running Repeater (resumed timer, suspend count 0) already
        // releases cleanly under the old code. Guards against regression.
        autoreleasepool {
            let r = Repeater(seconds: 1, callback: {})
            r.start()
        }
        XCTAssertTrue(true, "Process survived release of running Repeater")
    }

    func testDeinit_stressManyPausedRepeaters_doesNotCrash() {
        // Stress: a large fan-out of suspended-at-deinit Repeaters increases
        // the likelihood of hitting any latent libdispatch race on release.
        autoreleasepool {
            for _ in 0..<1_000 {
                let r = Repeater(seconds: 1, callback: {})
                r.start()
                r.pause()
            }
        }
        XCTAssertTrue(true, "Process survived stress-release of 1000 paused Repeaters")
    }
}

// MARK: - SMCHelper path-resolution tests

class SMCHelperTests: XCTestCase {
    // Regression test for a force-unwrap in SMCHelper.helper(_:) at
    // Kit/helpers.swift that crashed the app during startup when the bundled
    // `smc` binary was missing — a scenario reachable via a partial self-update
    // or any bundle-integrity failure. Because
    // AppDelegate.applicationDidFinishLaunching invokes
    // SMCHelper.shared.checkForUpdate() BEFORE the status-item creation in
    // icon(), a nil path from Bundle.main.path(forResource: "smc", ofType: nil)
    // manifested as "the app is running but no menu-bar icon appears"
    // (actually: the process crashed before reaching icon()).

    func testHelper_gracefullyHandlesMissingSMCBinary() {
        let original = SMCHelper.shared.resolveSMCPath
        SMCHelper.shared.resolveSMCPath = { nil }
        defer { SMCHelper.shared.resolveSMCPath = original }

        // setFanSpeed -> helper(_:) internally. Before the fix, the nil path
        // triggers a force-unwrap crash inside helper(_:). After the fix,
        // helper(_:) returns nil and setFanSpeed becomes a safe no-op.
        SMCHelper.shared.setFanSpeed(0, speed: 100)

        XCTAssertTrue(true, "App survived setFanSpeed with missing smc binary in bundle")
    }

    func testHelper_gracefullyHandlesMissingSMCBinary_onFanMode() {
        let original = SMCHelper.shared.resolveSMCPath
        SMCHelper.shared.resolveSMCPath = { nil }
        defer { SMCHelper.shared.resolveSMCPath = original }

        SMCHelper.shared.setFanMode(0, mode: 0)

        XCTAssertTrue(true, "App survived setFanMode with missing smc binary in bundle")
    }

    func testHelper_gracefullyHandlesMissingSMCBinary_onResetFanControl() {
        let original = SMCHelper.shared.resolveSMCPath
        SMCHelper.shared.resolveSMCPath = { nil }
        defer { SMCHelper.shared.resolveSMCPath = original }

        SMCHelper.shared.resetFanControl()

        XCTAssertTrue(true, "App survived resetFanControl with missing smc binary in bundle")
    }
}

// MARK: - StatusItemSlot helper tests
//
// Regression tests for NSStatusItem lifecycle: multiple call sites in the app
// reassigned a stored NSStatusItem property without first calling
// NSStatusBar.system.removeStatusItem on the prior item, orphaning it in the
// menu bar as a blank/ghost slot. StatusItemSlot.replace centralizes the
// correct sequence.

class StatusItemSlotTests: XCTestCase {
    // Weak-ref observation of NSStatusItem release is unreliable on macOS 26+
    // because the concrete NSSceneStatusItem class is retained by StatusBar
    // scene infrastructure after removeStatusItem(). Likewise, `isVisible`
    // doesn't update synchronously. Instead we verify the contract by
    // injecting the removal closure — StatusItemSlot.replace must invoke it
    // with the prior item, before assigning the new one.

    func testReplace_invokesRemovalForPriorItem() {
        let prior = NSStatusBar.system.statusItem(withLength: 10)
        let newItem = NSStatusBar.system.statusItem(withLength: 20)
        var slot: NSStatusItem? = prior
        var removed: [ObjectIdentifier] = []

        StatusItemSlot.replace(&slot, with: newItem, removeFromBar: {
            removed.append(ObjectIdentifier($0))
        })

        XCTAssertEqual(removed.count, 1, "removeFromBar should be called exactly once")
        XCTAssertEqual(removed.first, ObjectIdentifier(prior),
                       "removeFromBar should be called with the prior item")
        XCTAssertTrue(slot === newItem, "Slot should reference the new item")

        // Real cleanup — we used a fake removal, so clean up both items ourselves.
        NSStatusBar.system.removeStatusItem(prior)
        NSStatusBar.system.removeStatusItem(newItem)
        slot = nil
    }

    func testReplace_withNil_invokesRemovalForPrior() {
        let prior = NSStatusBar.system.statusItem(withLength: 10)
        var slot: NSStatusItem? = prior
        var removed: [ObjectIdentifier] = []

        StatusItemSlot.replace(&slot, with: nil, removeFromBar: {
            removed.append(ObjectIdentifier($0))
        })

        XCTAssertEqual(removed.count, 1)
        XCTAssertEqual(removed.first, ObjectIdentifier(prior))
        XCTAssertNil(slot, "Slot should be nil after replace with nil")

        NSStatusBar.system.removeStatusItem(prior)
    }

    func testReplace_intoEmptySlot_doesNotInvokeRemoval() {
        var slot: NSStatusItem? = nil
        let newItem = NSStatusBar.system.statusItem(withLength: 20)
        var removeCount = 0

        StatusItemSlot.replace(&slot, with: newItem, removeFromBar: { _ in removeCount += 1 })

        XCTAssertEqual(removeCount, 0, "removeFromBar must not be called when slot is empty")
        XCTAssertTrue(slot === newItem)

        NSStatusBar.system.removeStatusItem(newItem)
        slot = nil
    }

    func testReplace_intoEmptySlot_withNil_doesNotInvokeRemoval() {
        var slot: NSStatusItem? = nil
        var removeCount = 0

        StatusItemSlot.replace(&slot, with: nil, removeFromBar: { _ in removeCount += 1 })

        XCTAssertEqual(removeCount, 0)
        XCTAssertNil(slot)
    }
}

// MARK: - WidgetListRescue tests
//
// Regression tests for the "module enabled but no icon" symptom: in
// per-widget mode, if the user toggled every widget for a module off,
// Store.shared.string("\(module)_widget") becomes "" and every SWidget's
// isActive returns false. MenuBar.enable()'s widgets.forEach { $0.enable() }
// then becomes a no-op (each SWidget.enable guards on isActive), no status
// item is created, the module runs invisibly while its readers burn CPU.
// WidgetListRescue picks which widget type to force-activate to restore
// visibility.

class WidgetListRescueTests: XCTestCase {
    func testRescue_nonEmptyActive_returnsNil() {
        // Rescue is only needed when the active list is empty.
        let result = WidgetListRescue.rescueWidgetType(
            active: [.mini],
            all: [.mini, .lineChart],
            defaultType: .mini
        )
        XCTAssertNil(result)
    }

    func testRescue_emptyActive_returnsDefault() {
        // Prefer the module-declared default widget when it exists.
        let result = WidgetListRescue.rescueWidgetType(
            active: [],
            all: [.mini, .lineChart, .barChart],
            defaultType: .mini
        )
        XCTAssertEqual(result, .mini)
    }

    func testRescue_emptyActive_defaultNotInAll_returnsFirst() {
        // If the default somehow isn't an available widget, fall back to
        // the first-ordered widget so the module still shows up.
        let result = WidgetListRescue.rescueWidgetType(
            active: [],
            all: [.lineChart, .barChart],
            defaultType: .mini
        )
        XCTAssertEqual(result, .lineChart)
    }

    func testRescue_emptyAll_returnsNil() {
        // A module with no widgets is unrecoverable; nothing to force-activate.
        let result = WidgetListRescue.rescueWidgetType(
            active: [],
            all: [],
            defaultType: .mini
        )
        XCTAssertNil(result)
    }

    func testRescue_defaultUnknown_fallsBackToFirst() {
        // Some modules may not declare a meaningful default widget.
        let result = WidgetListRescue.rescueWidgetType(
            active: [],
            all: [.speed, .networkChart],
            defaultType: .unknown
        )
        XCTAssertEqual(result, .speed)
    }
}

// MARK: - Force-unwrap repair tests
//
// Regression tests for several as!/[0]/! force-unwraps that trapped on
// inputs users can reach in practice (empty Bluetooth characteristic data,
// IOReport schemas drifting across macOS versions). Each fix is covered by
// extracting the unsafe decoding into a pure function and testing its
// defensive behavior.

@testable import Bluetooth
@testable import CPU

class BluetoothBatteryDecodeTests: XCTestCase {
    func testBatteryLevel_fromEmptyData_returnsNil() {
        // Previously characteristic.value?[0] trapped on Data() (non-nil but
        // empty) because Data's subscript has a precondition on the index.
        XCTAssertNil(DevicesReader.batteryLevel(from: Data()))
    }

    func testBatteryLevel_fromNil_returnsNil() {
        XCTAssertNil(DevicesReader.batteryLevel(from: nil))
    }

    func testBatteryLevel_fromSingleByte_returnsThatByte() {
        XCTAssertEqual(DevicesReader.batteryLevel(from: Data([0x5A])), 0x5A)
    }

    func testBatteryLevel_fromMultiByte_returnsFirstByte() {
        // Bluetooth battery-service characteristics are single-byte percent;
        // if a device ever returns a wider payload, we want to decode the
        // first byte rather than drop the entire update.
        XCTAssertEqual(DevicesReader.batteryLevel(from: Data([0x42, 0x00, 0xFF])), 0x42)
    }
}

class CPUIOReportDecodeTests: XCTestCase {
    // Historically the IOReport decode force-cast `data as! [String: Any]`
    // and `dict["IOReportChannels"] as! CFArray`. An unexpected schema from
    // a new SoC/macOS combination would crash every FrequencyReader tick.
    // The defensive decode returns nil on bad input instead.

    func testParseChannels_onEmptyDictionary_returnsNil() {
        let empty = [:] as CFDictionary
        XCTAssertNil(FrequencyReader.parseIOReportChannels(data: empty))
    }

    func testParseChannels_onMissingChannelsKey_returnsNil() {
        let wrong: [String: Any] = ["NotIOReportChannels": "oops"]
        XCTAssertNil(FrequencyReader.parseIOReportChannels(data: wrong as CFDictionary))
    }

    func testParseChannels_onNonArrayChannels_returnsNil() {
        let wrong: [String: Any] = ["IOReportChannels": "not an array"]
        XCTAssertNil(FrequencyReader.parseIOReportChannels(data: wrong as CFDictionary))
    }

    func testParseChannels_onValidDictionary_returnsArray() {
        // Shape matches what IOReportCreateSamplesDelta returns in practice.
        let channels: [[String: Any]] = [["LegendChannel": "cpu"]]
        let payload: [String: Any] = ["IOReportChannels": channels]
        let result = FrequencyReader.parseIOReportChannels(data: payload as CFDictionary)
        XCTAssertNotNil(result)
        if let arr = result {
            XCTAssertEqual(CFArrayGetCount(arr), 1)
        }
    }
}
