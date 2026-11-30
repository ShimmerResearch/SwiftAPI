//
//  ShimmerSamplingRate.swift
//  ShimmerBluetooth
//
//  Created by Shimmer Engineering on 30/11/2026.
//

import Foundation

/// A Shimmer3 or Shimmer3R sampling rate and the 16-bit divider the firmware
/// holds for it, worked out as the Java driver does (DEV-1640).
///
/// The firmware samples at `32768 / divider` Hz. The divider is InfoMem bytes
/// 0-1 and the two bytes of SET_SAMPLING_RATE_COMMAND, least significant first.
/// The Java driver corrects a rate before it writes one
/// (`ShimmerDevice.correctSamplingRate`): it clamps the rate to 1-2048 Hz, takes
/// the clock over the next divider up if that is within 0.05 of exact, else
/// over the one below, and rounds that to two decimals. It then writes
/// `Math.round(32768 / rate)` (`convertSamplingRateFreqToBytes`). So 100 Hz is
/// set as 100.21 Hz and written as 327, 10 Hz as 3277, 10.2 Hz as 3213,
/// 1000 Hz as 32 (1024 Hz) and anything above 2048 Hz as 16. shimmer-host-core,
/// the C# API and the web SDK do the same, and each is tested against the 36
/// rates the Java driver wrote (`SamplingRateTest` here).
///
/// Until DEV-1640 this API had two other rules, as the web SDK had:
/// `sendSetSamplingRateCommand` truncated `32768 / rate` (10 Hz sent 3276) and
/// `updateInfoMemSamplingRate` rounded it (100 Hz wrote 328).
///
/// One deliberate difference from Java: a rate that is already the clock over
/// a whole divider keeps that divider. That is what a rate read from a device
/// always is, so writing it back never moves it. The Java driver's two-decimal
/// rounding moves some of those below about 18 Hz (13.1072 Hz, divider 2500,
/// becomes 13.11 Hz and is written as 2499), and it clamps a divider below 16
/// (above 2048 Hz).
public enum ShimmerSamplingRate {
    /// The clock the divider counts: 32768 Hz.
    public static let clockHz: Double = 32768

    /// The fastest rate the Java driver sets on a Shimmer3 or Shimmer3R
    /// (`calcMaxSamplingRate`).
    public static let maxRateHz: Double = 2048

    /// The largest divider the 16-bit field holds.
    public static let maxDivider = 0xFFFF

    /// Java's `Math.round`: halves round up, and a value that is not a number
    /// rounds to 0. Swift's `rounded()` takes halves away from zero, which
    /// agrees for the positive values here, but this says what it mirrors.
    static func javaRound(_ x: Double) -> Double {
        return x.isNaN ? 0 : (x + 0.5).rounded(.down)
    }

    /// The rate the Java driver sets when asked for `rateHz`
    /// (`ShimmerDevice.correctSamplingRate`): clamped to 1-2048 Hz, the clock
    /// over the next divider up if that is within 0.05 of exact, else over the
    /// one below, rounded to two decimals. 100 Hz gives 100.21 Hz. A rate that
    /// is not a number passes both clamps and rounds to 0, as in Java.
    public static func corrected(_ rateHz: Double) -> Double {
        var rate = rateHz
        if rate < 1 {
            rate = 1
        } else if rate > maxRateHz {
            rate = maxRateHz
        }
        let ticks = clockHz / rate
        let divider = ticks.rounded(.up) - ticks < 0.05 ? ticks.rounded(.up) : ticks.rounded(.down)
        return javaRound(clockHz / divider * 100) / 100
    }

    /// The 16-bit divider written for a sampling rate: the rate's own divider
    /// if it is already the clock over a whole one, else what the Java driver
    /// writes for it, `Math.round(32768 / corrected(rateHz))`. 100 Hz gives
    /// 327, 10 Hz 3277, 1000 Hz 32 (1024 Hz), and anything above 2048 Hz 16.
    /// nil for a rate that is not a positive number.
    public static func divider(forRate rateHz: Double) -> Int? {
        guard rateHz.isFinite, rateHz > 0 else { return nil }
        if let exact = exactDivider(rateHz) { return exact }
        let divider = javaRound(clockHz / corrected(rateHz))
        return Int(max(1, min(Double(maxDivider), divider)))
    }

    /// The rate a divider produces, `32768 / divider`, or nil for a divider
    /// that is not positive.
    public static func rate(forDivider divider: Int) -> Double? {
        guard divider > 0 else { return nil }
        return clockHz / Double(divider)
    }

    /// `infomem` with its sampling-rate bytes set to `divider(forRate:)`,
    /// least significant first. Unchanged for a rate that is not a positive
    /// number, or an InfoMem too short to hold the field.
    public static func infoMem(_ infomem: [UInt8], settingRate rateHz: Double) -> [UInt8] {
        let index = ConfigByteLayoutShimmer3.idxShimmerSamplingRate
        guard let value = ShimmerSamplingRate.divider(forRate: rateHz), infomem.count > index + 1 else {
            return infomem
        }
        var updated = infomem
        updated[index] = UInt8(value & 0xFF)
        updated[index + 1] = UInt8((value >> 8) & 0xFF)
        return updated
    }

    /// The divider a rate is the clock over exactly, or nil: what a rate read
    /// from a device always is. The tolerance covers the rounding in
    /// `32768 / divider` and back.
    static func exactDivider(_ rateHz: Double) -> Int? {
        let ticks = clockHz / rateHz
        let whole = ticks.rounded()
        guard whole >= 1, whole <= Double(maxDivider), abs(ticks - whole) <= 1e-9 * whole else {
            return nil
        }
        return Int(whole)
    }
}
