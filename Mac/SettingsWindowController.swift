//
//  SettingsWindowController.swift
//  Mini vMac Mac
//

import AppKit

/// The settings window with a toolbar item for each pane.
final class SettingsWindowController: NSWindowController {
    private let panes: [SettingsPane]

    init(delegate: AppDelegate) {
        panes = [
            ComputerPane(delegate, title: String(localized: "Computer", comment: "Settings pane"), symbol: "desktopcomputer"),
            DisksPane(delegate, title: String(localized: "Disks", comment: "Settings pane"), symbol: "externaldrive"),
            DisplayPane(delegate, title: String(localized: "Display", comment: "Settings pane"), symbol: "display"),
            ExchangePane(delegate, title: String(localized: "Exchange", comment: "Settings pane for the exchange of files"),
                         symbol: "folder"),
        ]
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for pane in panes {
            let item = NSTabViewItem(viewController: pane)
            item.label = pane.title ?? ""
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
        window.setFrameAutosaveName("Settings")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func sessionStateDidChange() {
        panes.filter(\.isViewLoaded).forEach { $0.update() }
    }
}

/// A form with a title and controls in each row, and a button at the bottom that starts the emulated Mac.
class SettingsPane: NSViewController {
    let symbol: String
    let settings = AppSettings.shared
    unowned let appDelegate: AppDelegate
    private let startButton = NSButton(title: "", target: nil, action: #selector(AppDelegate.restartEmulator))
    private static let width: CGFloat = 560

    init(_ appDelegate: AppDelegate, title: String, symbol: String) {
        self.appDelegate = appDelegate
        self.symbol = symbol
        super.init(nibName: nil, bundle: nil)
        self.title = title
        NotificationCenter.default.addObserver(self, selector: #selector(settingsDidChange),
                                               name: AppSettings.didChangeNotification, object: settings)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// The content above the start button.
    func makeContent() -> NSView { NSView() }

    /// Shows the current settings.
    func update() {
        startButton.title = appDelegate.session.isRunning ? String(localized: "Restart") : String(localized: "Start")
    }

    @objc private func settingsDidChange() {
        if isViewLoaded {
            update()
        }
    }

    override func loadView() {
        let hint = NSTextField(labelWithString: String(localized: "Changes apply at the next start of the emulated Mac."))
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        startButton.target = appDelegate
        let footer = NSStackView(views: [hint, startButton])
        footer.distribution = .equalSpacing

        let stack = NSStackView(views: [makeContent(), footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 20
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 16, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view = NSView()
        view.addSubview(stack)
        let bottom = stack.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: Self.width),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            bottom,
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ] + stack.arrangedSubviews.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48) })
        update()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        update()
        preferredContentSize = view.fittingSize
    }

    // MARK: Controls

    func makeForm(_ rows: [(title: String, views: [NSView])]) -> NSGridView {
        let grid = NSGridView(views: rows.map { row in
            let label = NSTextField(labelWithString: row.title)
            let content = NSStackView(views: row.views)
            content.orientation = .vertical
            content.alignment = .leading
            content.spacing = 6
            return [label, content]
        })
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = 150
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 12
        grid.columnSpacing = 8
        return grid
    }

    func makePopUp(_ action: Selector) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = self
        button.action = action
        return button
    }

    func makeCheckbox(_ title: String, _ action: Selector) -> NSButton {
        NSButton(checkboxWithTitle: title, target: self, action: action)
    }

    func makeHint(_ text: String = "") -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 340
        return label
    }

    /// Fills a pop-up button with values and their titles.
    func fill(_ button: NSPopUpButton, _ items: [(title: String, value: AnyHashable?)], selected: AnyHashable?) {
        button.removeAllItems()
        for item in items {
            button.addItem(withTitle: item.title)
            button.lastItem?.representedObject = item.value
        }
        button.selectItem(at: items.firstIndex { $0.value == selected } ?? -1)
    }

    func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        if let window = view.window {
            alert.beginSheetModal(for: window)
        }
    }
}

// MARK: - Computer

private final class ComputerPane: SettingsPane {
    private lazy var modelButton = makePopUp(#selector(selectModel))
    private lazy var modelHint = makeHint()
    private lazy var ramButton = makePopUp(#selector(selectRAM))
    private lazy var speedButton = makePopUp(#selector(selectSpeed))
    private lazy var restButton = makeCheckbox(String(localized: "Reduce processor load when idle"), #selector(toggleRest))
    private lazy var soundButton = makeCheckbox(String(localized: "Play the sound of the emulated Mac"), #selector(toggleSound))
    private let romLabel = NSTextField(labelWithString: "")

    override func makeContent() -> NSView {
        romLabel.lineBreakMode = .byTruncatingMiddle
        romLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
        let chooseButton = NSButton(title: String(localized: "Choose…"), target: self, action: #selector(chooseROM))
        return makeForm([
            (String(localized: "Model:"), [modelButton, modelHint]),
            (String(localized: "Memory:"), [ramButton]),
            (String(localized: "ROM:"), [NSStackView(views: [romLabel, chooseButton])]),
            (String(localized: "Speed:"), [
                speedButton, restButton,
                makeHint(String(localized: """
                    The emulated Mac slows down while it waits for input. Turn this off if games or other programs run too \
                    slowly or not smoothly.
                    """)),
            ]),
            (String(localized: "Sound:"), [soundButton]),
        ])
    }

    override func update() {
        super.update()
        let model = settings.model, machine = settings.machine
        fill(modelButton, MacModel.allCases.map { ("\($0.name) (\($0.processor))", $0) }, selected: model)
        modelHint.stringValue = switch model {
        case .mac128K:
            String(localized: "The original Macintosh of 1984, for systems up to 3.")
        case .plus:
            String(localized: "Black and white, for the systems 1 to 7.5.")
        case .macII:
            String(localized: "With colors and larger screens, for the systems 6 and 7.")
        }
        fill(ramButton, model.ramSizes.map { (Self.title(forRAM: $0), $0) }, selected: machine.ramSize)
        fill(speedButton, AppSettings.speeds.map { (MainMenu.title(forSpeed: $0), $0) }, selected: machine.speed)
        restButton.state = settings.restsWhenIdle ? .on : .off
        soundButton.state = settings.isSoundOn ? .on : .off
        romLabel.stringValue = machine.romURL?.lastPathComponent
            ?? String(localized: "None", comment: "No ROM file is selected")
        romLabel.toolTip = machine.romURL?.path(percentEncoded: false)
    }

    private static func title(forRAM size: Int) -> String {
        size < 1 << 20
            ? String(localized: "\(size >> 10) KB", comment: "Memory size")
            : String(localized: "\((Double(size) / Double(1 << 20)).formatted()) MB", comment: "Memory size")
    }

    @objc private func selectModel(_ sender: NSPopUpButton) {
        if let model = sender.selectedItem?.representedObject as? MacModel {
            settings.model = model
            _ = appDelegate.resources.configureExistingFiles(for: model)
        }
    }

    @objc private func selectRAM(_ sender: NSPopUpButton) {
        if let size = sender.selectedItem?.representedObject as? Int {
            settings.machine.ramSize = size
        }
    }

    @objc private func selectSpeed(_ sender: NSPopUpButton) {
        if let speed = sender.selectedItem?.representedObject as? Int {
            settings.machine.speed = speed
        }
    }

    @objc private func toggleRest(_ sender: NSButton) {
        settings.restsWhenIdle = sender.state == .on
    }

    @objc private func toggleSound(_ sender: NSButton) {
        settings.isSoundOn = sender.state == .on
    }

    @objc private func chooseROM(_ sender: Any?) {
        guard let window = view.window else { return }
        let model = settings.model
        let panel = NSOpenPanel()
        panel.directoryURL = DataFolder.url
        panel.message = String(localized: "Choose the ROM file of a \(model.name).",
                               comment: "The argument is a product name such as Macintosh Plus.")
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            if let data = try? Data(contentsOf: url), model.accepts(rom: data) {
                self.settings[model].romPath = DataFolder.storedPath(for: url)
            } else {
                DispatchQueue.main.async {
                    self.showError(String(localized: "“\(url.lastPathComponent)” is not a ROM of the \(model.name)."),
                                   String(localized: "The file must be an unchanged copy with \(model.romSize >> 10) KB."))
                }
            }
        }
    }
}

// MARK: - Disks

private final class DisksPane: SettingsPane, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let addButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private lazy var removeButton = NSButton(image: NSImage(systemSymbolName: "minus", accessibilityDescription: nil) ?? NSImage(),
                                             target: self, action: #selector(removeDisks))
    private lazy var restoreButton = NSButton(title: String(localized: "Restore Original State…"), target: self,
                                              action: #selector(restoreDisk))
    private lazy var titleLabel = NSTextField(labelWithString: "")

    private static let nameColumn = NSUserInterfaceItemIdentifier("name")
    private static let protectionColumn = NSUserInterfaceItemIdentifier("protection")
    private static let rowType = NSPasteboard.PasteboardType("de.cafe-megabyte.minivmac.disk-row")

    private var disks: [DiskImage] {
        get { settings.machine.disks ?? [] }
        set { settings.machine.disks = newValue }
    }

    override func makeContent() -> NSView {
        let nameColumn = NSTableColumn(identifier: Self.nameColumn)
        nameColumn.title = String(localized: "Disk Image")
        nameColumn.width = 370
        let protectionColumn = NSTableColumn(identifier: Self.protectionColumn)
        protectionColumn.title = String(localized: "Write Protected")
        protectionColumn.width = 110
        protectionColumn.resizingMask = []
        table.addTableColumn(nameColumn)
        table.addTableColumn(protectionColumn)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.rowHeight = 24
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([Self.rowType, .fileURL])
        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.heightAnchor.constraint(equalToConstant: 190).isActive = true

        addButton.addItem(withTitle: "")
        addButton.item(at: 0)?.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        addButton.setAccessibilityLabel(String(localized: "Add Disk Image"))
        addButton.imagePosition = .imageOnly
        addButton.menu?.autoenablesItems = true
        addButton.menu?.addItem(withTitle: String(localized: "Choose Disk Image…"), action: #selector(chooseDisk),
                                keyEquivalent: "").target = self
        addButton.menu?.addItem(withTitle: String(localized: "Download Startup Disk"), action: #selector(downloadDisk),
                                keyEquivalent: "").target = self
        removeButton.setAccessibilityLabel(String(localized: "Remove Disk Image"))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [addButton, removeButton, spacer, restoreButton])

        let stack = NSStackView(views: [
            titleLabel, scrollView, buttons,
            makeHint(String(localized: """
                The emulated Mac starts from the first disk. Drag the disks to change their order. Before a disk image is \
                used for the first time, the app keeps a copy of its original state.
                """)),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.arrangedSubviews.dropFirst().forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        (stack.arrangedSubviews.last as? NSTextField)?.preferredMaxLayoutWidth = 500
        return stack
    }

    override func update() {
        super.update()
        titleLabel.stringValue = String(localized: "Disks of the \(settings.model.name):",
                                        comment: "The argument is a product name such as Macintosh Plus.")
        let selection = table.selectedRowIndexes
        table.reloadData()
        table.selectRowIndexes(selection.filteredIndexSet { $0 < disks.count }, byExtendingSelection: false)
        updateButtons()
    }

    private func updateButtons() {
        removeButton.isEnabled = !table.selectedRowIndexes.isEmpty
        restoreButton.isEnabled = table.selectedRowIndexes.count == 1
            && appDelegate.session.hasSnapshot(of: disks[table.selectedRow].url)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { disks.count }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let disk = disks[row]
        if column?.identifier == Self.protectionColumn {
            let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleProtection))
            button.state = disk.isReadOnly ? .on : .off
            button.tag = row
            button.setAccessibilityLabel(String(localized: "Write Protected"))
            return button
        }
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: disk.name)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.textField = label
        cell.toolTip = disk.url.path(percentEncoded: false)
        let views: [NSView]
        if !disk.exists {
            label.textColor = .disabledControlTextColor
            views = [label, badge(String(localized: "Missing", comment: "The file of a disk image does not exist"))]
        } else if row == 0 {
            views = [label, badge(String(localized: "Startup Disk"))]
        } else if row >= settings.model.driveCount {
            views = [label, badge(String(localized: "No Free Drive"))]
        } else {
            views = [label]
        }
        let stack = NSStackView(views: views)
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private func badge(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        return label
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        tableView.setDropRow(row, dropOperation: .above)
        return info.draggingSource as? NSTableView === tableView ? .move : .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let rows = (info.draggingPasteboard.pasteboardItems ?? []).compactMap {
            $0.string(forType: Self.rowType).flatMap(Int.init)
        }
        if rows.isEmpty {
            let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
            return add(urls.filter { !$0.hasDirectoryPath }, at: row)
        }
        var disks = disks
        disks.move(fromOffsets: IndexSet(rows.filter(disks.indices.contains)), toOffset: row)
        self.disks = disks
        return true
    }

    // MARK: Actions

    @discardableResult
    private func add(_ urls: [URL], at row: Int) -> Bool {
        var disks = disks
        let new = urls.map { DiskImage(url: $0) }.filter { disk in !disks.contains { $0.path == disk.path } }
        disks.insert(contentsOf: new, at: min(row, disks.count))
        if !new.isEmpty {
            self.disks = disks
        }
        return !new.isEmpty
    }

    @objc private func toggleProtection(_ sender: NSButton) {
        guard disks.indices.contains(sender.tag) else { return }
        disks[sender.tag].isReadOnly = sender.state == .on
    }

    @objc private func chooseDisk(_ sender: Any?) {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = DataFolder.url
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { response in
            if response == .OK {
                self.add(panel.urls, at: self.disks.count)
            }
        }
    }

    @objc private func downloadDisk(_ sender: Any?) {
        guard let window = view.window else { return }
        let model = settings.model, kind = Resources.Kind.startupDisk(model)
        Task {
            if await appDelegate.download(kind, in: window), model == settings.model {
                add([DataFolder.url.appending(path: kind.fileName)], at: 0)
            }
        }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(downloadDisk) else { return true }
        let kind = Resources.Kind.startupDisk(settings.model)
        return kind.url != nil && !DiskImage(url: DataFolder.url.appending(path: kind.fileName)).exists
    }

    @objc private func removeDisks(_ sender: Any?) {
        // The files stay where they are
        var disks = disks
        for row in table.selectedRowIndexes.reversed() {
            disks.remove(at: row)
        }
        table.deselectAll(nil)
        self.disks = disks
    }

    @objc private func restoreDisk(_ sender: Any?) {
        guard let window = view.window, disks.indices.contains(table.selectedRow) else { return }
        let disk = disks[table.selectedRow]
        let alert = NSAlert()
        alert.messageText = String(localized: "Restore the original state of “\(disk.name)”?")
        alert.informativeText = appDelegate.session.isRunning
            ? String(localized: "All changes to this disk since its first use are lost. The emulated Mac is restarted.")
            : String(localized: "All changes to this disk since its first use are lost.")
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Restore")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn {
                Task { await self.appDelegate.session.restoreSnapshot(of: disk.url) }
            }
        }
    }
}

private extension Array {
    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moved = source.map { self[$0] }
        let target = destination - source.count(in: 0..<destination)
        for index in source.reversed() {
            remove(at: index)
        }
        insert(contentsOf: moved, at: target)
    }
}

// MARK: - Display

private final class DisplayPane: SettingsPane {
    private lazy var resolutionButton = makePopUp(#selector(selectResolution))
    private lazy var resolutionHint = makeHint()
    private lazy var pixelSizeButton = makePopUp(#selector(selectPixelSize))
    private lazy var colorButton = makePopUp(#selector(selectColors))
    private lazy var colorHint = makeHint()
    private lazy var scalingButton = makePopUp(#selector(selectScaling))
    private lazy var fullScreenButton = makeCheckbox(String(localized: "Use full screen"), #selector(toggleFullScreen))
    private lazy var mouseButton = makeCheckbox(String(localized: "Capture the mouse in full screen"), #selector(toggleMouseCapture))

    override func makeContent() -> NSView {
        makeForm([
            (String(localized: "Resolution:"), [resolutionButton, resolutionHint]),
            (String(localized: "Pixel size:"), [pixelSizeButton]),
            (String(localized: "Colors:"), [colorButton, colorHint]),
            (String(localized: "Scaling:"), [scalingButton]),
            (String(localized: "Full screen:"), [
                fullScreenButton, mouseButton,
                makeHint(String(localized: """
                    While the emulated Mac has the keyboard, hold down the Fn or Globe key to reach the menu bar. Fn-F \
                    switches full screen on and off.
                    """)),
            ]),
        ])
    }

    override func update() {
        super.update()
        let model = settings.model, machine = settings.machine
        let resolutions = model.resolutions(bitsPerPixel: machine.bitsPerPixel)
        fill(resolutionButton, [(String(localized: "Size of the Window"), nil)]
            + resolutions.map { ("\($0.width) × \($0.height)", $0) }, selected: machine.resolution)
        resolutionButton.menu?.insertItem(.separator(), at: 1)
        resolutionHint.stringValue = machine.resolution == nil
            ? String(localized: "The emulated screen gets the size that the window has at the start.")
            : String(localized: "The window enlarges the emulated screen and keeps its proportions.")

        fill(pixelSizeButton, [(String(localized: "Automatic"), 0)] + [1, 2, 3, 4].map { (size: Int) in
            (String(localized: "\(size) pixels", comment: "Width of an emulated pixel on the real screen"), size)
        }, selected: settings.pixelSize)
        pixelSizeButton.isEnabled = machine.resolution == nil

        let depths = model.hasColor ? AppSettings.colorDepths : [1]
        fill(colorButton, depths.map { (Self.title(forColors: $0), $0) }, selected: machine.bitsPerPixel)
        colorButton.isEnabled = model.hasColor
        colorHint.isHidden = machine.bitsPerPixel == 1
        colorHint.stringValue = machine.bitsPerPixel > 8
            ? String(localized: """
                Needs 32-Bit QuickDraw, which is part of System 7. Without it the picture stays black and white.
                """)
            : String(localized: "If the picture is still black and white, choose the colors in the Monitors control panel.")

        fill(scalingButton, [
            (String(localized: "Sharp", comment: "Scaling of the picture"), ScalingMode.sharp),
            (String(localized: "Sharp, whole multiples only", comment: "Scaling of the picture"), ScalingMode.wholeMultiples),
            (String(localized: "Smooth", comment: "Scaling of the picture"), ScalingMode.smooth),
        ], selected: settings.scaling)
        fullScreenButton.state = settings.startsInFullScreen ? .on : .off
        mouseButton.state = settings.capturesMouse ? .on : .off
    }

    private static func title(forColors bitsPerPixel: Int) -> String {
        switch bitsPerPixel {
        case 1: String(localized: "Black and White")
        case 16: String(localized: "Thousands of Colors")
        case 32: String(localized: "Millions of Colors")
        default: String(localized: "\(1 << bitsPerPixel) Colors")
        }
    }

    @objc private func selectResolution(_ sender: NSPopUpButton) {
        settings.machine.resolution = sender.selectedItem?.representedObject as? Resolution
    }

    @objc private func selectPixelSize(_ sender: NSPopUpButton) {
        if let size = sender.selectedItem?.representedObject as? Int {
            settings.pixelSize = size
        }
    }

    @objc private func selectColors(_ sender: NSPopUpButton) {
        if let depth = sender.selectedItem?.representedObject as? Int {
            settings.machine.bitsPerPixel = depth
        }
    }

    @objc private func selectScaling(_ sender: NSPopUpButton) {
        if let scaling = sender.selectedItem?.representedObject as? ScalingMode {
            settings.scaling = scaling
        }
    }

    @objc private func toggleFullScreen(_ sender: NSButton) {
        appDelegate.setFullScreen(sender.state == .on)
    }

    @objc private func toggleMouseCapture(_ sender: NSButton) {
        settings.capturesMouse = sender.state == .on
    }
}

// MARK: - Exchange

private final class ExchangePane: SettingsPane {
    private lazy var enabledButton = makeCheckbox(String(localized: "Insert the exchange disk at the start"), #selector(toggleEnabled))
    private let pathControl = NSPathControl()

    override func makeContent() -> NSView {
        pathControl.pathStyle = .standard
        pathControl.isEditable = false
        pathControl.widthAnchor.constraint(equalToConstant: 340).isActive = true
        pathControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let chooseButton = NSButton(title: String(localized: "Choose…"), target: self, action: #selector(chooseFolder))
        let showButton = NSButton(title: String(localized: "Show in Finder"), target: appDelegate,
                                  action: #selector(AppDelegate.showExchangeFolder))
        return makeForm([
            (String(localized: "Exchange disk:"), [
                enabledButton,
                makeHint(String(localized: """
                    The app makes a disk with the files of the folder. What the emulated Mac changes on it gets back into \
                    the folder. To add new files from the folder, eject the disk and choose “Insert Exchange Disk” in the \
                    File menu.
                    """)),
            ]),
            (String(localized: "Folder:"), [pathControl, NSStackView(views: [chooseButton, showButton])]),
        ])
    }

    override func update() {
        super.update()
        enabledButton.state = settings.usesExchangeDisk ? .on : .off
        pathControl.url = settings.exchangeFolder
    }

    @objc private func toggleEnabled(_ sender: NSButton) {
        settings.usesExchangeDisk = sender.state == .on
    }

    @objc private func chooseFolder(_ sender: Any?) {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = settings.exchangeFolder
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url {
                self.settings.exchangeFolder = url
            }
        }
    }
}
