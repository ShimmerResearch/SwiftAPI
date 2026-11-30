//
//  SamplingRateTest.swift
//  ShimmerBluetoothTests
//
//  Created by Shimmer Engineering on 30/11/2026.
//

import XCTest
@testable import ShimmerBluetooth

/// DEV-1640: a Shimmer3 or Shimmer3R sampling rate becomes the divider the Java
/// driver writes for it, on both of this API's paths.
///
/// The Java driver corrects a rate before it writes it
/// (`ShimmerDevice.correctSamplingRate`: clamped to 1-2048 Hz, the clock over the
/// next divider up if within 0.05 of exact, else over the one below, rounded to
/// two decimals) and writes `Math.round(32768 / rate)`
/// (`convertSamplingRateFreqToBytes`). This API's `sendSetSamplingRateCommand`
/// truncated (10 Hz sent 3276) and its `updateInfoMemSamplingRate` rounded
/// (100 Hz wrote 328). Both now use `ShimmerSamplingRate`.
///
/// The vectors are shimmer-host-core's: what the Java driver set and wrote for
/// 36 rates (tests/data/java_config_sampling_rate.txt, from
/// tools/java-reference/ConfigWriteReference.java at Shimmer-Java-Android-API
/// master 667c93c8), config bytes 0-1 read as the divider. Every configuration
/// in that file gives the same three columns for a rate, so one copy is here.
///
/// `Shimmer3Protocol` needs a live `CBPeripheral`, so no test can build one:
/// what it sends is tested through the functions it calls.
final class SamplingRateTest: XCTestCase {

    /// (asked Hz, the rate the Java driver set, the divider it wrote)
    static let java: [(asked: Double, set: Double, divider: Int)] = [
        (1.0, 1.0, 32768),
        (1.5, 1.5, 21845),
        (3.0, 3.0, 10923),
        (7.5, 7.5, 4369),
        (10.0, 10.0, 3277),
        (12.5, 12.5, 2621),
        (13.1072, 13.11, 2499),
        (15.0, 15.0, 2185),
        (20.0, 20.0, 1638),
        (25.0, 25.01, 1310),
        (25.6, 25.6, 1280),
        (30.0, 30.01, 1092),
        (50.0, 50.03, 655),
        (51.2, 51.2, 640),
        (60.0, 60.01, 546),
        (75.0, 75.16, 436),
        (100.0, 100.21, 327),
        (102.4, 102.4, 320),
        (120.0, 120.03, 273),
        (128.0, 128.0, 256),
        (200.0, 201.03, 163),
        (204.8, 204.8, 160),
        (240.0, 240.94, 136),
        (256.0, 256.0, 128),
        (400.0, 404.54, 81),
        (480.0, 481.88, 68),
        (500.0, 504.12, 65),
        (512.0, 512.0, 64),
        (800.0, 799.22, 41),
        (960.0, 963.76, 34),
        (1000.0, 1024.0, 32),
        (1024.0, 1024.0, 32),
        (1600.0, 1638.4, 20),
        (1920.0, 1927.53, 17),
        (2048.0, 2048.0, 16),
        (4000.0, 2048.0, 16),
    ]

    /// 13.1072 Hz is exactly the clock over 2500. The Java driver rounds it to
    /// 13.11 Hz and writes 2499; this API keeps 2500, so a rate read from a
    /// device that holds it writes back unchanged.
    static let exactKept = 13.1072

    static func expected(_ v: (asked: Double, set: Double, divider: Int)) -> Int {
        return v.asked == exactKept ? 2500 : v.divider
    }

    func testTheVectorsAreTheThirtySixRates() {
        XCTAssertEqual(Self.java.count, 36)
    }

    func testCorrectsEveryRateAsTheJavaDriverDoes() {
        for v in Self.java {
            XCTAssertEqual(ShimmerSamplingRate.corrected(v.asked), v.set, "\(v.asked) Hz")
        }
    }

    func testWritesTheDividerTheJavaDriverWritesButKeepsAnExactOne() {
        for v in Self.java {
            XCTAssertEqual(ShimmerSamplingRate.divider(forRate: v.asked), Self.expected(v), "\(v.asked) Hz")
        }
    }

    func testTruncatingAndRoundingEachMissedTheJavaDivider() {
        // What the two paths wrote before DEV-1640, against what they write
        // now: the rates where they differ are the defect, so this pins which
        // ones they were.
        let truncated = Self.java.filter { Int(32768 / $0.asked) != Self.expected($0) }.map { $0.asked }
        XCTAssertEqual(truncated, [3.0, 10.0, 15.0, 800.0, 4000.0])
        let rounded = Self.java.filter { Int((32768 / $0.asked).rounded()) != Self.expected($0) }.map { $0.asked }
        XCTAssertEqual(rounded, [25.0, 75.0, 100.0, 200.0, 240.0, 400.0, 500.0, 1000.0, 4000.0])
    }

    func testKeepsEveryDividerADeviceCanHoldFromItsRate() {
        for d in 1...ShimmerSamplingRate.maxDivider {
            guard let rate = ShimmerSamplingRate.rate(forDivider: d) else {
                XCTFail("divider \(d) has no rate")
                return
            }
            let back = ShimmerSamplingRate.divider(forRate: rate)
            if back != d {
                XCTFail("divider \(d) (\(rate) Hz) came back as \(String(describing: back))")
                return
            }
        }
    }

    func testCorrectsARateThatIsNotANumberToZeroAsJavaDoes() {
        XCTAssertEqual(ShimmerSamplingRate.corrected(.nan), 0)
    }

    func testRefusesARateThatIsNotAPositiveNumber() {
        for hz in [0.0, -1.0, Double.nan, Double.infinity, -Double.infinity] {
            XCTAssertNil(ShimmerSamplingRate.divider(forRate: hz), "\(hz) Hz")
        }
        XCTAssertNil(ShimmerSamplingRate.rate(forDivider: 0))
    }

    /// A 384-byte InfoMem, every byte 0xAA, so a write to the wrong byte shows.
    static let blankInfoMem = [UInt8](repeating: 0xAA, count: 384)

    func testUpdateInfoMemWritesTheJavaDividerLeastSignificantFirst() {
        for v in Self.java {
            let written = ShimmerSamplingRate.infoMem(Self.blankInfoMem, settingRate: v.asked)
            XCTAssertEqual(Int(written[0]) | (Int(written[1]) << 8), Self.expected(v), "\(v.asked) Hz")
            XCTAssertEqual(Array(written[2...]), Array(Self.blankInfoMem[2...]), "\(v.asked) Hz touched other bytes")
        }
        let hundred = ShimmerSamplingRate.infoMem(Self.blankInfoMem, settingRate: 100)
        XCTAssertEqual(Array(hundred[0...1]), [0x47, 0x01], "100 Hz writes 327, where this API wrote 328")
    }

    func testUpdateInfoMemWritesBackTheDividerAConfigurationWasReadWith() {
        for d in [8, 16, 64, 327, 328, 2500, 3212, 32768, 0xFFFF] {
            var infomem = Self.blankInfoMem
            infomem[0] = UInt8(d & 0xFF)
            infomem[1] = UInt8(d >> 8)
            // What Shimmer3InfoMem and an inquiry read the rate as
            let rate = 32768.0 / Double(d)
            XCTAssertEqual(ShimmerSamplingRate.infoMem(infomem, settingRate: rate), infomem, "\(d)")
        }
    }

    func testUpdateInfoMemLeavesTheInfoMemAloneForARateThatIsNotAPositiveNumber() {
        for hz in [0.0, -1.0, Double.nan, Double.infinity] {
            XCTAssertEqual(ShimmerSamplingRate.infoMem(Self.blankInfoMem, settingRate: hz), Self.blankInfoMem, "\(hz) Hz")
        }
        XCTAssertEqual(ShimmerSamplingRate.infoMem([0xAA], settingRate: 100), [0xAA], "too short to hold the field")
    }

    func testTheSamplingRateIndexMatchesByDivider() {
        let rates: [Double] = [1.0, 10.2, 51.2, 102.4, 204.8, 256.0, 512.0, 1024.0]
        for (index, hz) in rates.enumerated() {
            // As asked for, and as the device reads back after it was set
            XCTAssertEqual(Shimmer3Protocol.samplingRateIndex(forRate: hz), index, "\(hz) Hz")
            let divider = ShimmerSamplingRate.divider(forRate: hz)!
            XCTAssertEqual(Shimmer3Protocol.samplingRateIndex(forRate: 32768.0 / Double(divider)), index,
                           "\(hz) Hz read back from divider \(divider)")
            XCTAssertEqual(Shimmer3Protocol.SamplingRate.fromValue(Double(index))?.rawValue, hz)
        }
        // 10.2 Hz is divider 3213 (10.1985 Hz); 3212 (10.2017 Hz) is none of them
        XCTAssertEqual(ShimmerSamplingRate.divider(forRate: 10.2), 3213)
        XCTAssertEqual(Shimmer3Protocol.samplingRateIndex(forRate: 32768.0 / 3212), 0)
        XCTAssertEqual(Shimmer3Protocol.samplingRateIndex(forRate: 0), 0)
    }
}
