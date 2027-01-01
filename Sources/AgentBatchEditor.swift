import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AgentBatchEditor: View {
    @EnvironmentObject private var library: CardLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var plan: AgentBatchPlan?
    @State private var importing = false
    @State private var error: String?
    @State private var notice: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "document.on.document")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Art.warmInk)
                    .frame(width: 44, height: 44)
                    .background(Art.wash, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("批量编辑资料").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text("银行、卡片和权益").font(.subheadline).foregroundStyle(Art.muted)
                }
                Spacer()
            }
            .padding(22)
            Divider()
            if let plan {
                preview(plan)
            } else {
                draft
            }
            Divider()
            footer
        }
        .frame(width: 690, height: 545)
        .background(Art.sidebar)
        .foregroundStyle(Art.ink)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], onCompletion: openFile)
    }

    private var draft: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("打开 JSON 文件…", systemImage: "folder") { importing = true }
                Button("复制示例", systemImage: "doc.on.doc") { copy(AgentBatch.example, message: "已复制示例") }
                Spacer()
                Button("复制现有资料", systemImage: "square.on.square", action: copyExisting)
                    .help("包含银行资料、卡名、年费和待办细则")
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .accessibilityLabel("批量编辑 JSON")
                if text.isEmpty {
                    Text("在这里粘贴 Agent 整理的 JSON")
                        .foregroundStyle(Art.muted)
                        .padding(.horizontal, 13)
                        .padding(.top, 13)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(Art.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Art.stroke).allowsHitTesting(false) }
        }
        .padding(22)
    }

    private func preview(_ plan: AgentBatchPlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                if plan.rows.isEmpty {
                    Text("没有需要保存的更改。").font(.headline)
                } else {
                    let additions = plan.rows.count(where: \.isNew)
                    Text("\(additions) 项新增 · \(plan.rows.count - additions) 项更新")
                        .font(.headline)
                    ForEach(plan.rows) { row in
                        HStack(spacing: 11) {
                            Image(systemName: row.symbol)
                                .foregroundStyle(Art.warmInk)
                                .frame(width: 23)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.title).font(.subheadline.weight(.semibold))
                                if !row.fields.isEmpty {
                                    Text(row.fields.joined(separator: " · ")).font(.caption).foregroundStyle(Art.muted)
                                }
                            }
                            Spacer()
                            Text(row.isNew ? "新增" : "更新")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Art.warmInk)
                        }
                        .padding(12)
                        .background(Art.surface, in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let notice {
                Text(notice).font(.caption).foregroundStyle(Art.muted)
            }
            Spacer()
            Button("取消", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            if let plan {
                Button("返回编辑") { self.plan = nil; error = nil }
                Button("保存 \(plan.rows.count) 项") { save(plan) }
                    .buttonStyle(StudioActionButtonStyle(prominent: true))
                    .disabled(plan.rows.isEmpty || library.busy)
            } else {
                Button("预览变更", action: prepare)
                    .buttonStyle(StudioActionButtonStyle(prominent: true))
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(17)
    }

    private func prepare() {
        error = nil
        notice = nil
        do {
            plan = try AgentBatch.decode(Data(text.utf8)).plan(in: library.data)
        } catch let failure {
            error = failure.localizedDescription
        }
    }

    private func save(_ plan: AgentBatchPlan) {
        do {
            try library.commit(plan.apply(to: library.data))
            library.announce("已保存 \(plan.rows.count) 项资料")
            dismiss()
        } catch let failure {
            self.plan = nil
            error = failure.localizedDescription
        }
    }

    private func openFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= 2_000_000, let draft = String(data: data, encoding: .utf8) else {
                throw AgentBatch.Problem("请选择 2 MB 以内的 UTF‑8 JSON 文件。")
            }
            text = draft
            error = nil
            notice = nil
        } catch let failure {
            error = failure.localizedDescription
        }
    }

    private func copyExisting() {
        do {
            copy(try AgentBatch.shareableText(library.data), message: "已复制现有资料")
        } catch let failure {
            error = failure.localizedDescription
        }
    }

    private func copy(_ text: String, message: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            error = nil
            notice = message
        } else {
            error = "无法写入剪贴板。"
        }
    }
}
