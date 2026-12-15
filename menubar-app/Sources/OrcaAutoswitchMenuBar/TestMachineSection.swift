import SwiftUI

/// "Máy test Linux" in the popover: the collapsed label carries the one-line summary
/// (slots, queue, CPU, RAM); expanded it shows the gauges and what each busy slot is running.
struct TestMachineSection: View {
    let monitor: TestMachineMonitor
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            details.padding(.top, 8)
        } label: {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 8) {
            Label("Máy test Linux", systemImage: "server.rack")
                .foregroundStyle(tint)
            switch monitor.reading {
            case .loading:
                Text("đang kiểm…").foregroundStyle(.secondary)
            case .online(let status):
                Text(status.summary).foregroundStyle(.secondary).monospacedDigit()
            case .offline(let message):
                Text(message).foregroundStyle(.red)
            }
        }
        .font(.callout)
        .lineLimit(1)
    }

    private var tint: Color {
        switch monitor.reading {
        case .loading: return .secondary
        case .offline: return .red
        case .online(let status):
            switch status.alert {
            case .normal: return .green
            case .busy: return .orange
            case .overloaded: return .red
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let status = monitor.status {
                gauges(status)
                slots(status)
            }
            HStack(spacing: 8) {
                Text(checkedText).font(.caption).foregroundStyle(.secondary)
                Button {
                    Task { await monitor.refresh() }
                } label: {
                    Label("Kiểm lại", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(monitor.isChecking)
            }
        }
    }

    private func gauges(_ status: TestMachineStatus) -> some View {
        HStack(spacing: 24) {
            gauge(title: "CPU", used: status.cpuBusy,
                  text: "\(Int(status.cpuBusy.rounded()))% · tải \(status.load.map { TestMachineFormat.gb($0) }.joined(separator: " / ")) · \(status.threads) luồng")
            gauge(title: "RAM", used: 100 * status.memUsedGB / max(1, status.memTotalGB),
                  text: "\(TestMachineFormat.gb(status.memUsedGB)) / \(TestMachineFormat.gb(status.memTotalGB)) GB · swap \(TestMachineFormat.gb(status.swapUsedGB)) GB")
            Text("Bật \(TestMachineFormat.gb(status.uptimeHours)) giờ")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func gauge(title: String, used: Double, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(text).font(.caption.monospacedDigit())
            }
            UsageBar(used: used, height: 6).frame(width: 220)
        }
    }

    private func slots(_ status: TestMachineStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(slotHeader(status)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 15)) { context in
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    ForEach(status.busySlots, id: \.number) { slot in
                        GridRow {
                            Text("\(slot.number)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(slot.projectLabel).font(.caption.weight(.medium)).lineLimit(1)
                            Text(slot.command ?? "")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 520, alignment: .leading)
                            Text(slot.startedAt.map { TestMachineFormat.elapsed(since: $0, now: context.date) } ?? "")
                                .font(.caption.monospacedDigit())
                                .gridColumnAlignment(.trailing)
                        }
                        .help("\(slot.directory ?? "")\n\(slot.command ?? "")")
                    }
                }
            }
        }
    }

    private func slotHeader(_ status: TestMachineStatus) -> String {
        var text = "SLOT ĐANG CHẠY \(status.busySlots.count)/\(status.slots.count)"
        if status.queued > 0 { text += " · \(status.queued) JOB ĐANG CHỜ" }
        let free = status.freeSlotNumbers
        if !free.isEmpty { text += " · trống: " + free.map(String.init).joined(separator: " ") }
        return text
    }

    private var checkedText: String {
        guard let checkedAt = monitor.checkedAt else { return "Chưa kiểm lần nào" }
        return "Kiểm lúc \(checkedAt.formatted(date: .omitted, time: .standard)) · tự kiểm mỗi 15 giây qua ssh linuxtest"
    }
}
