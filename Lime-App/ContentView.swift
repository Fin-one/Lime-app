import AppKit
import SwiftUI

#Preview {
    ContentView()
}

struct ContentView: View {
    @AppStorage(LimeRunner.showStatsKey) private var showStats = false
    @AppStorage(LimeRunner.argumentsKey) private var arguments = ""
    @AppStorage(LimeRunner.selectedPrefixKey) private var selectedPrefixPath = ""
    @State private var prefixes: [LimeRunner.Prefix] = []
    @State private var items: [AppItem] = []
    @State private var selectedAppID: AppItem.ID?
    @State private var icons: [AppItem.ID: NSImage] = [:]
    @State private var menuRevision = 0
    @State private var prefixName = ""
    @State private var showingCreatePrefix = false
    @State private var creatingPrefix = false
    @State private var prefixToDelete: LimeRunner.Prefix?
    @State private var showingDeletePrefix = false
    @State private var errorTitle: LocalizedStringKey = ""
    @State private var errorMessage = ""
    @State private var showingError = false

    private let columns = [
        GridItem(
            .adaptive(minimum: 64, maximum: 64),
            spacing: 12,
            alignment: .top
        )
    ]


    var body: some View {
        NavigationStack {
            NavigationSplitView {
                Form {
                    Picker("Prefix", selection: $selectedPrefixPath) {
                        if prefixes.isEmpty {
                            Text("No prefixes found").tag("")
                        }
                        ForEach(prefixes) { prefix in
                            Text(prefix.name).tag(prefix.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(prefixes.isEmpty)

                    createPrefixButton(fullWidth: true)

                    Button("Delete", role: .destructive) {
                        prefixToDelete = selectedPrefix
                        showingDeletePrefix = prefixToDelete != nil
                    }
                    .buttonStyle(DeletePrefixButtonStyle())
                    .accessibilityLabel("Delete Prefix")
                    .disabled(selectedPrefix == nil || creatingPrefix)

                    Toggle("Show stats", isOn: $showStats)

                    TextField("Arguments", text: $arguments)
                        .textFieldStyle(.roundedBorder)
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .navigationSplitViewColumnWidth(227).navigationSplitViewColumnWidth(min: 227, ideal: 200, max: 227)

            } detail: {
                if prefixes.isEmpty {
                    VStack(spacing: 12) {
                        Text("No prefixes found")
                            .font(.headline)
                        createPrefixButton()
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if items.isEmpty {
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
                            .frame(minHeight: viewport.size.height, alignment: .topLeading)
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
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        refresh()
                    }
                    .disabled(prefixes.isEmpty)
                }
            }
        }
        .onAppear { refresh() }
        .onChange(of: selectedPrefixPath) {
            refresh()
        }
        .task(id: menuRevision) { await loadIcons() }
        .alert("Create Prefix", isPresented: $showingCreatePrefix) {
            TextField("Prefix name", text: $prefixName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createPrefix() }
                .disabled(prefixName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("Delete Prefix?", isPresented: $showingDeletePrefix, presenting: prefixToDelete) { prefix in
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { deletePrefix(prefix) }
        } message: { prefix in
            Text("Move “\(prefix.name)” and its installed apps to the Trash?\n\(prefix.id)")
        }
        .alert(errorTitle, isPresented: $showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }

    private var selectedPrefix: LimeRunner.Prefix? {
        prefixes.first { $0.id == selectedPrefixPath }
    }

    private func createPrefixButton(fullWidth: Bool = false) -> some View {
        Button {
            prefixName = ""
            showingCreatePrefix = true
        } label: {
            Group {
                if creatingPrefix {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Creating Prefix…")
                    }
                } else {
                    Label("Create Prefix", systemImage: "plus")
                }
            }
            .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .disabled(creatingPrefix)
    }

    private func createPrefix() {
        let name = prefixName
        creatingPrefix = true
        Task {
            defer { creatingPrefix = false }
            do {
                let prefix = try await LimeRunner.createPrefix(named: name)
                refresh(selecting: prefix.id)
            } catch {
                showError("Unable to create prefix", error)
            }
        }
    }

    private func refresh(selecting path: String? = nil) {
        prefixes = LimeRunner.prefixes()
        let preferredPath = LimeRunner.preferredPrefix(in: prefixes, selectedPath: path ?? selectedPrefixPath)?.id ?? ""
        if preferredPath == selectedPrefixPath {
            loadStartMenu()
        } else {
            selectedPrefixPath = preferredPath
        }
    }

    private func deletePrefix(_ prefix: LimeRunner.Prefix) {
        defer { refresh() }
        do {
            try LimeRunner.deletePrefix(prefix)
        } catch {
            showError("Unable to delete prefix", error)
        }
    }

    private func loadStartMenu() {
        items = selectedPrefix.map { LimeRunner.applications(in: $0) } ?? []
        selectedAppID = nil
        let currentIDs = Set(items.map(\.id))
        icons = icons.filter { currentIDs.contains($0.key) }
        menuRevision += 1
    }

    private func loadIcons() async {
        var unresolved: [AppItem] = []
        for item in items {
            guard !Task.isCancelled else { return }
            let image = await WindowsIcon.image(for: item.shortcut, in: item.prefix.directory)
            guard !Task.isCancelled else { return }
            if let image {
                icons[item.id] = NSImage(cgImage: image, size: .zero)
            } else {
                unresolved.append(item)
            }
        }

        for item in unresolved {
            guard !Task.isCancelled else { return }
            let data = await LimeRunner.iconData(for: item)
            guard !Task.isCancelled else { return }
            icons[item.id] = data.flatMap(NSImage.init(data:))
        }
    }

    private func appTile(for item: AppItem) -> some View {
        AppTile(
            name: item.name,
            icon: icons[item.id],
            isSelected: selectedAppID == item.id,
            onSelect: { selectedAppID = item.id },
            onLaunch: { launchApp(item) }
        )
    }

    private func launchApp(_ item: AppItem) {
        let launchArguments = arguments
        let statsEnabled = showStats
        Task {
            do {
                try await LimeRunner.launch(item, arguments: launchArguments, showStats: statsEnabled)
            } catch {
                showError("Unable to launch", error)
            }
        }
    }

    private func showError(_ title: LocalizedStringKey, _ error: Error) {
        errorTitle = title
        errorMessage = error.localizedDescription
        showingError = true
    }
}

private struct DeletePrefixButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        let red = Color(red: 0.88, green: 0.24, blue: 0.13)
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(red)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(red.opacity(configuration.isPressed ? 0.36 : 0.24), in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

private struct AppTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var launchAnimationCount = 0

    let name: String
    let icon: NSImage?
    let isSelected: Bool
    let onSelect: () -> Void
    let onLaunch: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        let animateLaunch = !reduceMotion

        VStack(spacing: 8) {
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "app")
                        .font(.title2)
                }
            }
            .frame(width: 24, height: 24)

            Text(name)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(4)
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(isSelected ? Color.accentColor.opacity(0.5) : Color.clear, in: shape)
        .keyframeAnimator(initialValue: CGFloat(1), trigger: launchAnimationCount) { tile, scale in
            tile.scaleEffect(animateLaunch ? scale : 1)
        } keyframes: { _ in
            CubicKeyframe(0.94, duration: 0.09)
            CubicKeyframe(1.04, duration: 0.16)
            CubicKeyframe(1, duration: 0.15)
        }
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            onSelect()
            if animateLaunch {
                launchAnimationCount += 1
            }
            onLaunch()
        })
    }
}
