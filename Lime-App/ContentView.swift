import SwiftUI

#Preview {
    ContentView()
}

private struct AppItem: Identifiable {
    let id: String
    let name: String
    let icon: Image
}

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isEnabled = false
    @State private var text = ""
    @State private var selected = "1"
    @State private var selectedAppID: AppItem.ID?

    private let items = [
        AppItem(id: "some-game", name: "some game", icon: Image(systemName: "square.grid.2x2.fill")),
        AppItem(id: "some-game1", name: "some game", icon: Image(systemName: "square.grid.2x2.fill")),
        AppItem(id: "some-game2", name: "some game", icon: Image(systemName: "square.grid.2x2.fill")),
        AppItem(id: "some-game3", name: "some game", icon: Image(systemName: "square.grid.2x2.fill")),
        AppItem(id: "some-game4", name: "some game", icon: Image(systemName: "square.grid.2x2.fill")),
        AppItem(id: "some-game5", name: "some game", icon: Image(systemName: "square.grid.2x2.fill"))
    ]
    let options = ["1", "2", "3"]

    let columns = [
        GridItem(
            .adaptive(minimum: 64, maximum: 64),
            spacing: 12,
            alignment: .top
        )
    ]


    var body: some View {
        NavigationStack{
            NavigationSplitView {
                Form {
                    Picker("Prefix", selection: $selected) {
                        ForEach(options, id: \.self) { option in
                            Text(option).tag(option)
                        }
                    }
                    .pickerStyle(.menu)

                    Toggle("Show stats", isOn: $isEnabled)

                    TextField("Argumets", text: $text)
                             .textFieldStyle(.roundedBorder)
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .navigationSplitViewColumnWidth(227).navigationSplitViewColumnWidth(min: 227, ideal: 200, max: 227)

            } detail: {
                if items.isEmpty {
                    Text("No apps found")
                } else {
                    GeometryReader { viewport in
                        ScrollView {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                                ForEach(items) { item in
                                    appTile(for: item)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                         
                            .background {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selectedAppID = nil
                                    }
                            }
                        }
                    }
                }
            }.toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Обновить", systemImage: "arrow.clockwise") {
                        // refresh
                    }
                }
            }
        }
    }

    private func appTile(for item: AppItem) -> some View {
        let isSelected = selectedAppID == item.id
        let shape = RoundedRectangle(cornerRadius: 16)

        return VStack(spacsing: 8) {
            item.icon
                .font(.title2)

            Text(item.name)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(4)
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(isSelected ? Color.accentColor.opacity(0.5) : Color.clear, in: shape)
        .contentShape(shape)
        .onTapGesture {
            selectedAppID = item.id
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            selectedAppID = item.id
            launchApp(item)
        })
    }

    private func launchApp(_ item: AppItem) {
        print("Launch: \(item.name)")
    }
}
