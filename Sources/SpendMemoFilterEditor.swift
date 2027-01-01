import SwiftUI

struct SpendMemoFilterEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedKeyword: UUID?
    @State private var filters: [SpendMemoFilter]
    @State private var error: String?

    let save: ([SpendMemoFilter]) throws -> Void

    init(filters: [SpendMemoFilter], save: @escaping ([SpendMemoFilter]) throws -> Void) {
        _filters = State(initialValue: filters)
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("自定义流水筛选").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("关键词会匹配收款人或备注。也可以用表情符号。")
                    .font(.subheadline)
                    .foregroundStyle(Art.muted)
            }
            .padding(20)

            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach($filters) { $filter in
                        let id = filter.id
                        HStack(spacing: 10) {
                            TextField("显示名称（选填）", text: $filter.name)
                            TextField("关键词", text: $filter.keyword)
                                .focused($focusedKeyword, equals: id)
                            Button("移除筛选", systemImage: "trash") {
                                filters.removeAll { $0.id == id }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("移除这项筛选")
                        }
                    }
                    if filters.isEmpty {
                        Text("还没有自定义筛选").font(.callout).foregroundStyle(Art.muted)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: CGFloat(min(max(filters.count, 1), 6)) * 32 + 38)

            Divider()
            if let error {
                Text(error).font(.caption).foregroundStyle(Art.warmInk)
                    .padding(.horizontal, 18).padding(.top, 12)
            }
            HStack {
                Button("添加筛选", systemImage: "plus") {
                    let filter = SpendMemoFilter(keyword: "")
                    filters.insert(filter, at: 0)
                    focusedKeyword = filter.id
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: saveChanges)
                    .buttonStyle(StudioActionButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(filters.contains { !$0.isValid })
            }
            .padding(18)
        }
        .frame(width: 470)
        .background(Art.sidebar)
        .foregroundStyle(Art.ink)
    }

    private func saveChanges() {
        let cleaned = filters.map { filter in
            var filter = filter
            filter.name = filter.name.trimmingCharacters(in: .whitespacesAndNewlines)
            filter.keyword = filter.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            return filter
        }
        do {
            try save(cleaned)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
