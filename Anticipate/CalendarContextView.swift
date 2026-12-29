import AppKit
import SwiftUI

@MainActor
struct CalendarContextView: View {
    @ObservedObject var monitor: CalendarMonitor
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "calendar")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(accent)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Calendar")
                        .font(.title2.weight(.semibold))
                    Text(statusLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if monitor.state == .connected {
                    Button {
                        monitor.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Refresh calendar")
                    .accessibilityLabel("Refresh calendar")
                    Button("Disconnect") { monitor.disconnect() }
                } else if monitor.state == .requesting {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Connect Calendar") { monitor.connect() }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                }
            }

            switch monitor.state {
            case .disconnected:
                explanation(
                    title: "Know what’s coming up",
                    detail: "Connect your Mac’s calendar to see upcoming events and the time until your next meeting."
                )
                Text("macOS requires full calendar access to read events. Anticipate never changes events, and calendar information stays in memory.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .requesting:
                explanation(
                    title: "Waiting for permission",
                    detail: "Allow calendar access in the macOS permission dialog to continue."
                )
            case .unavailable(let message):
                explanation(title: "Calendar permission needed", detail: message)
            case .failed(let message):
                explanation(title: "Calendar unavailable", detail: message)
            case .connected:
                if let context = monitor.context {
                    connectedContent(context)
                } else {
                    ProgressView("Loading events…")
                }
            }
        }
        .padding(22)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.secondary.opacity(0.13), lineWidth: 1)
        }
    }

    private var statusLabel: String {
        switch monitor.state {
        case .connected: return "Connected · Next 7 days"
        case .requesting: return "Connecting"
        case .unavailable: return "Permission unavailable"
        case .failed: return "Not connected"
        case .disconnected: return "Not connected"
        }
    }

    private func explanation(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func connectedContent(_ context: CalendarContext) -> some View {
        if let event = context.featuredEvent {
            featuredCard(event, context: context)
        } else if context.events.isEmpty {
            explanation(
                title: "Your calendar is clear",
                detail: "No events scheduled for the next seven days."
            )
        } else {
            explanation(
                title: "No timed events upcoming",
                detail: "All-day events appear below."
            )
        }

        if !context.otherEvents.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("Schedule")
                    .font(.subheadline.weight(.semibold))
                ForEach(Array(context.otherEvents.prefix(5))) { event in
                    scheduleRow(event, now: context.now)
                }
                if context.otherEvents.count > 5 {
                    Text("+\(context.otherEvents.count - 5) more events in the next 7 days")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        HStack(spacing: 5) {
            Image(systemName: "lock")
            Text("Calendar events are read-only and not saved to the activity log.")
            Spacer()
            Text("Updated \(context.now.formatted(.dateTime.hour().minute()))")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func featuredCard(_ event: CalendarEventSnapshot, context: CalendarContext) -> some View {
        let active = event.isInProgress(at: context.now)
        return HStack(alignment: .center, spacing: 15) {
            VStack(alignment: .leading, spacing: 7) {
                Label(active ? "In progress" : "Next timed event",
                      systemImage: active ? "clock.fill" : "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Text(event.title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                Text(timeRange(event, now: context.now))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 4) {
                if active {
                    Text("Now").font(.title2.weight(.semibold))
                    Text("Until \(event.end.formatted(.dateTime.hour().minute()))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(countdown(event, now: context.now))
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                    Text("until start").font(.caption).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.trailing)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func scheduleRow(_ event: CalendarEventSnapshot, now: Date) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(event.isAllDay ? Color.secondary.opacity(0.4) : accent.opacity(0.7))
                .frame(width: 3, height: 29)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(timeRange(event, now: now))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !event.isAllDay && event.isInProgress(at: now) {
                Text("In progress")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(accent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func timeRange(_ event: CalendarEventSnapshot, now: Date) -> String {
        let calendar = Calendar.current
        let date = calendar.isDate(event.start, inSameDayAs: now)
            ? "Today"
            : event.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if event.isAllDay {
            let lastDay = calendar.date(byAdding: .second, value: -1, to: event.end) ?? event.end
            if !calendar.isDate(event.start, inSameDayAs: lastDay) {
                return "\(date) – \(lastDay.formatted(.dateTime.month(.abbreviated).day())) · All day"
            }
            return "\(date) · All day"
        }
        let start = event.start.formatted(.dateTime.hour().minute())
        let end: String
        if calendar.isDate(event.start, inSameDayAs: event.end) {
            end = event.end.formatted(.dateTime.hour().minute())
        } else {
            end = event.end.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        }
        return "\(date) · \(start) – \(end)"
    }

    private func countdown(_ event: CalendarEventSnapshot, now: Date) -> String {
        let minutes = event.minutesUntilStart(at: now)
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 24 * 60 {
            let hours = minutes / 60
            let remainder = minutes % 60
            return remainder == 0 ? "\(hours) h" : "\(hours) h \(remainder) m"
        }
        let days = minutes / (24 * 60)
        let hours = (minutes % (24 * 60)) / 60
        return hours == 0 ? "\(days) d" : "\(days) d \(hours) h"
    }
}
