import SwiftUI
import UserNotifications

enum RestTimer {
    static let duration: TimeInterval = 180
    private static let notificationID = "rest"

    /// The first call shows the notification prompt, when the user starts their first rest.
    static func scheduleNotification() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = "Time for your next set."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: duration, repeats: false)
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: notificationID, content: content, trigger: trigger)
        )
    }

    static func cancelNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationID])
    }
}

struct RestTimerSheet: View {
    let startedAt: Date
    let onSkip: () -> Void

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(startedAt))
            let isOver = elapsed >= RestTimer.duration
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: isOver ? "bell.fill" : "figure.cooldown")
                    .font(.system(size: 72))
                Text(isOver ? "Rest over" : "Rest")
                    .font(.title)
                Text(Duration.seconds(elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 96, weight: .semibold))
                    .monospacedDigit()
                Spacer()
                Button(action: onSkip) {
                    Text(isOver ? "Done" : "Skip")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(isOver ? .white : .primary)
            .background(isOver ? AnyShapeStyle(.red) : AnyShapeStyle(.background))
        }
    }
}
