import SwiftUI
import DiskhoundCore

struct ActivityView: View {
    @Bindable var appState: AppState
    @State private var filter = 0
    @State private var period = 0
    @State private var search = ""
    @State private var outcome = 0
    var body: some View {
        let l = appState.l10n
        let from = Date().addingTimeInterval(-Double([90, 1, 7, 30][period]) * 86400)
        let items = appState.recentAlerts.filter { event in
            let cleanup = event.level.hasPrefix("cleanup.")
            guard event.timestamp > from, search.isEmpty || (event.title + event.body).localizedCaseInsensitiveContains(search),
                  outcome == 0 || (outcome == 1) == event.delivered else { return false }
            switch filter {
            case 1: return cleanup
            case 2: return event.level == "spike"
            case 3: return !cleanup && event.level != "spike"
            default: return true
            }
        }
        let groups = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.timestamp) }
        VStack {
            HStack {
                TextField(l.t("Search events", "搜索活动"), text: $search)
                Picker("", selection: $period) {
                    Text("90d").tag(0)
                    Text("24h").tag(1)
                    Text("7d").tag(2)
                    Text("30d").tag(3)
                }.labelsHidden().frame(width: 86)
                Picker("", selection: $filter) {
                    Text(l.t("All", "全部")).tag(0)
                    Text(l.t("Cleanups", "清理")).tag(1)
                    Text(l.t("Spikes", "骤降")).tag(2)
                    Text(l.t("Alerts", "告警")).tag(3)
                }.labelsHidden().frame(width: 120)
                Picker("", selection: $outcome) {
                    Text(l.t("Any outcome", "所有结果")).tag(0)
                    Text(l.t("Success", "成功")).tag(1)
                    Text(l.t("Failed / stopped", "失败或停止")).tag(2)
                }.labelsHidden().frame(width: 136)
            }.padding(.horizontal).padding(.top)
            List {
                ForEach(groups.keys.sorted(by: >), id: \.self) { day in
                    Section(day.formatted(date: .abbreviated, time: .omitted)) {
                        ForEach(groups[day] ?? []) { e in
                            HStack(alignment: .top) {
                                Text(e.timestamp, style: .time).monospacedDigit().foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(e.title).bold()
                                    Text(e.body).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                                Spacer()
                                Text(e.level).font(.caption).foregroundStyle(e.delivered ? Color.secondary : Color.red)
                            }.padding(.vertical, 5)
                        }
                    }
                }
            }.overlay {
                if items.isEmpty { ContentUnavailableView(l.t("No matching events", "暂无匹配活动"), systemImage: "clock") }
            }
        }
    }
}
