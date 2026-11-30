import Foundation
import MetricKit
import os
#if canImport(StateReporting)
import StateReporting
#endif

/// MetricKit, on the device only (2026-10-03).
///
/// iOS hands the app one metrics payload a day (launch time, hangs, memory,
/// CPU) and a diagnostics payload after a crash, hang, CPU or disk-write
/// blowup. Nothing here leaves the phone: Crease's App Privacy label does not
/// declare Performance Data or Crash Data, so sending these to the backend
/// would need the label changed first (owner's call). Each payload is logged
/// under the "metrics" category, readable from a TestFlight phone with
///
///     log stream --predicate 'subsystem == "com.divinedavis.crease" && category == "metrics"'
///
/// (Console.app, phone attached). The same numbers from every phone whose owner
/// shares analytics with developers reach the Xcode Organizer without any of
/// this; scripts/organizer-report.py prints them on every ship.
final class Metrics: NSObject, MXMetricManagerSubscriber {
    static let shared = Metrics()
    private let log = Logger(subsystem: "com.divinedavis.crease", category: "metrics")

    @MainActor func start() {
        MXMetricManager.shared.add(self)
        if #available(iOS 27.0, *) { ScreenStates.start() }
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads {
            log.notice("metrics \(p.latestApplicationVersion, privacy: .public): \(String(decoding: p.jsonRepresentation(), as: UTF8.self), privacy: .public)")
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads {
            let crashes = p.crashDiagnostics?.count ?? 0, hangs = p.hangDiagnostics?.count ?? 0
            log.error("diagnostics: \(crashes) crash(es), \(hangs) hang(s): \(String(decoding: p.jsonRepresentation(), as: UTF8.self), privacy: .public)")
        }
    }
}

/// Which screen the customer is on, reported to MetricKit's state reporting
/// (iOS 27), so the daily metrics arrive split by app state: hangs and
/// hitches while booking are told apart from those on Home or Activity.
///
/// Labels are fixed screen names only, never anything about the customer or
/// an order. Like the rest of Metrics, the reports are logged on the phone
/// ("metrics" category) and go nowhere else.
@MainActor
enum ScreenStates {
    static let domain = "com.divinedavis.crease.screen"

    /// The screens a state is reported for.
    enum Screen: String {
        case signedOut, home, services, activity, account, booking
    }

    private static var last: Screen?

    static func enter(_ screen: Screen) {
        guard screen != last else { return }
        last = screen
        if #available(iOS 27.0, *) { Reporter.shared.report(screen.rawValue) }
    }

    @available(iOS 27.0, *)
    static func start() { Reporter.shared.listen() }

    @available(iOS 27.0, *)
    private final class Reporter {
        static let shared = Reporter()
        private let reporter = StateReporter<Never, Never>.reporter(for: ScreenStates.domain)
        private let manager = MetricManager(enabledStateReportingDomains: [StateReportingDomain(rawValue: ScreenStates.domain)])
        private var listening: Task<Void, Never>?
        private let log = Logger(subsystem: "com.divinedavis.crease", category: "metrics")

        func report(_ label: String) {
            reporter.reportTransition(to: label)
        }

        func listen() {
            guard listening == nil else { return }
            let manager = manager, log = log
            listening = Task.detached(priority: .utility) {
                let encoder = JSONEncoder()
                encoder.userInfo[MetricReport.encodingFormatKey] = MetricReport.EncodingFormat.byStateReportingDomain
                for await report in manager.metricReports {
                    let json = (try? encoder.encode(report)).map { String(decoding: $0, as: UTF8.self) } ?? "unencodable"
                    log.notice("metrics by screen: \(json, privacy: .public)")
                }
            }
        }
    }
}
