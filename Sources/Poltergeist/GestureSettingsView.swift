import AppKit
import PoltergeistCore

/// Settings' second tab: the gestures as a list, with + and − under it, and
/// the selected one's editor beside it, as a Mac settings window lists
/// accounts or rules. One gesture's options at a time.
final class GestureSettingsView: VStack {
  private var state: SettingsViewState?
  private var settings: AppSettings?

  convenience init(settings: AppSettings, state: SettingsViewState, status: SystemStatus) {
    let model = GesturesModel(settings: settings, state: state, status: status)
    let list = GestureList(model)
    let invalid = Label(style: .description, colour: .systemRed) {
      "\(settings.invalidGestureCount) gesture(s) in preferences are invalid. They are "
        + "ignored, and kept in preferences for you to correct."
    }.visible { settings.invalidGestureCount > 0 }
    let column = VStack(spacing: 6, insets: NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 0)) {
      list
      HStack(spacing: 2) {
        Self.symbolButton("plus", named: "Add Gesture", help: "Add a gesture") { model.add() }
        Self.symbolButton("minus", named: "Delete Gesture", help: "Delete the selected gesture") {
          model.deleteSelected()
        }.enabled { state.selection != nil }
        Spacer()
        MoreButton([("Restore Defaults…", { model.confirmRestore() })])
      }
      invalid
    }
    let detail = GestureDetail(model)
    self.init(spacing: 0) {
      PermissionBanner(status)
      HStack(spacing: 0, alignment: .top) {
        column
        detail
      }
    }
    self.state = state
    self.settings = settings
    // The list at its widest where there is room, which there is at the
    // window's least width; the editor takes the rest.
    let widest = column.widthAnchor.constraint(equalToConstant: 360)
    widest.priority = .defaultHigh
    NSLayoutConstraint.activate([
      column.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
      column.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
      widest,
      column.heightAnchor.constraint(equalTo: detail.heightAnchor),
    ])
    // After the list changed, from outside too (`defaults write`).
    observe { _ in
      let rows = settings.rows
      state.keepSelection(in: rows)
    }
  }

  /// The tab shown, the first time and again (a tab that is not shown is
  /// taken out of the window, and its layers stop playing): the first
  /// gesture is selected if none is, and the preview plays from the
  /// beginning.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil, let state, let settings else { return }
    state.selectFirstIfNone(of: settings.rows)
    state.restartPreview()
  }

  private static func symbolButton(
    _ symbol: String, named name: String, help: String, action: @escaping @MainActor () -> Void
  ) -> Button {
    let button = Button(symbol: symbol, named: name, action: action)
    button.toolTip = help
    button.width(22).height(22)
    return button
  }
}

/// Gestures do nothing without the permission: said on the Gestures tab
/// too, with the same button as on the General tab.
final class PermissionBanner: VStack {
  convenience init(_ status: SystemStatus) {
    let message = SymbolLabel(frame: .zero).observe { label in
      if status.isGranted {
        label.show(
          "You have granted Poltergeist access to control select apps only: gestures do "
            + "nothing in other apps.",
          symbol: "exclamationmark.triangle.fill", colour: .systemOrange)
      } else {
        label.show(
          "Gestures do nothing until you grant Poltergeist access in \(PermissionPane.name).",
          symbol: "exclamationmark.triangle.fill", colour: .systemRed)
      }
    }
    self.init(spacing: 0) {
      HStack(spacing: 16, insets: .init(horizontal: 20, vertical: 10)) {
        message
        Button("Open System Settings") { status.openPermission() }
      }
      Divider()
    }
    visible { status.grant != .all }
  }
}

/// What the tab's parts do with the gestures: the list, its buttons and the
/// editor read and change them through this.
@MainActor
final class GesturesModel {
  let settings: AppSettings
  let state: SettingsViewState
  let status: SystemStatus

  init(settings: AppSettings, state: SettingsViewState, status: SystemStatus) {
    self.settings = settings
    self.state = state
    self.status = status
  }

  func row(_ id: GestureRow.ID) -> GestureRow? { settings.rows.first { $0.id == id } }

  /// Changes that gesture, wherever it is in the list by now, in one write.
  func edit(_ id: GestureRow.ID, _ change: (inout GestureRow) -> Void) {
    guard let index = settings.rows.firstIndex(where: { $0.id == id }) else { return }
    var row = settings.rows[index]
    change(&row)
    if row != settings.rows[index] { settings.rows[index] = row }
  }

  /// Titles of the other enabled gestures with that one's keys.
  func clashTitles(_ id: GestureRow.ID) -> [String] {
    guard let index = settings.rows.firstIndex(where: { $0.id == id }) else { return [] }
    let others = WindowGesture.conflicts(in: settings.gestures)[index] ?? []
    return others.map { settings.gestures[$0].title }
  }

  /// The other enabled gestures that have the same keys as that one.
  func clashes(with id: GestureRow.ID) -> Set<GestureRow.ID> {
    guard let index = settings.rows.firstIndex(where: { $0.id == id }) else { return [] }
    let others = WindowGesture.conflicts(in: settings.gestures)[index] ?? []
    return Set(others.map { settings.rows[$0].id })
  }

  /// What needs attention about that gesture.
  func warnings(_ id: GestureRow.ID) -> [GestureWarning] {
    guard let index = settings.rows.firstIndex(where: { $0.id == id }) else { return [] }
    return GestureWarning.of(
      settings.rows[index].gesture,
      hasClash: WindowGesture.conflicts(in: settings.gestures)[index] != nil,
      isNativeDragOn: status.systemDrag.isOn,
      // Without the permission at all the tab says so on its own.
      virtualPressArrives: status.grant.virtualPressArrives || !status.isGranted)
  }

  /// Points at the gestures that now have that one's keys.
  func flashClashes(with id: GestureRow.ID) { state.flash(clashes(with: id)) }

  func add() {
    let row = GestureRow(gesture: WindowGesture(operation: .move, modifiers: []))
    settings.rows.append(row)
    state.selection = row.id
  }

  func move(from source: Int, to destination: Int) {
    var rows = settings.rows
    guard rows.indices.contains(source) else { return }
    let row = rows.remove(at: source)
    rows.insert(row, at: min(rows.count, destination > source ? destination - 1 : destination))
    if rows != settings.rows { settings.rows = rows }
  }

  /// Nothing to lose in a gesture without commands; ask otherwise.
  func deleteSelected() {
    guard let id = state.selection, let row = row(id) else { return }
    guard row.gesture.commands.contains(where: { !$0.command.isEmpty }) else { return delete(id) }
    confirm(
      "Delete this gesture?", row.gesture.title, button: "Delete"
    ) { [self] in delete(id) }
  }

  func confirmRestore() {
    confirm(
      "Replace all gestures with the two default ones?",
      "Your gestures and their commands will be deleted.", button: "Restore Defaults"
    ) { [self] in
      settings.resetGestures()
      state.selection = settings.rows.first?.id
    }
  }

  private func delete(_ id: GestureRow.ID) {
    if state.selection == id {
      state.selection = SettingsViewState.selection(afterDeleting: id, from: settings.rows)
    }
    state.flashing.remove(id)
    settings.rows.removeAll { $0.id == id }
  }

  /// Asks on the settings window before something is lost.
  private func confirm(
    _ question: String, _ detail: String, button: String, then act: @escaping @MainActor () -> Void
  ) {
    let alert = NSAlert()
    alert.messageText = question
    alert.informativeText = detail
    alert.addButton(withTitle: button).hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    let answered = { (response: NSApplication.ModalResponse) in
      if response == .alertFirstButtonReturn { act() }
    }
    if let window = NSApp.keyWindow {
      alert.beginSheetModal(for: window, completionHandler: answered)
    } else {
      answered(alert.runModal())
    }
  }
}

/// A button that is a sign and shows a menu: what else can be done here.
private final class MoreButton: NSButton {
  private var actions: [@MainActor () -> Void] = []

  convenience init(_ actions: [(title: String, action: @MainActor () -> Void)]) {
    self.init(frame: .zero)
    self.actions = actions.map(\.action)
    image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More")
    imagePosition = .imageOnly
    isBordered = false
    contentTintColor = .secondaryLabelColor
    toolTip = "More"
    let menu = NSMenu()
    for (index, item) in actions.enumerated() {
      let item = NSMenuItem(title: item.title, action: #selector(chosen), keyEquivalent: "")
      item.target = self
      item.tag = index
      menu.addItem(item)
    }
    self.menu = menu
    target = self
    action = #selector(showMenu)
    fixedWidth()
  }

  @objc private func showMenu() {
    menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 4), in: self)
  }

  @objc private func chosen(_ item: NSMenuItem) {
    if actions.indices.contains(item.tag) { actions[item.tag]() }
  }
}

// MARK: - List

/// The gestures, in order (where gestures clash the first fires): a table
/// whose rows are dragged into order, selected, and deleted with ⌫.
private final class GestureList: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
  private let table = KeyedTableView()
  private var model: GesturesModel?
  /// The rows shown, by identity.
  private var ids: [GestureRow.ID] = []
  private var isFollowing = false
  private static let rowType = NSPasteboard.PasteboardType("com.arrelid.poltergeist.gesture-row")
  private static let column = NSUserInterfaceItemIdentifier("gesture")

  convenience init(_ model: GesturesModel) {
    self.init(frame: .zero)
    self.model = model
    let column = NSTableColumn(identifier: Self.column)
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.headerView = nil
    table.style = .fullWidth
    table.usesAutomaticRowHeights = true
    table.allowsEmptySelection = true
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    table.gridStyleMask = []
    table.dataSource = self
    table.delegate = self
    table.registerForDraggedTypes([Self.rowType])
    table.setDraggingSourceOperationMask(.move, forLocal: true)
    table.setAccessibilityLabel("Gestures")
    table.onDelete = { model.deleteSelected() }
    documentView = table
    hasVerticalScroller = true
    autohidesScrollers = true
    borderType = .lineBorder
    observe { view in
      // Other rows: made again. The same ones follow their gestures
      // themselves (`GestureListCell`).
      let ids = model.settings.rows.map(\.id)
      if ids != view.ids {
        view.ids = ids
        view.table.reloadData()
      }
      view.select(model.state.selection)
    }
  }

  private func select(_ id: GestureRow.ID?) {
    let wanted = id.flatMap { ids.firstIndex(of: $0) }
    guard table.selectedRow != wanted ?? -1 else { return }
    isFollowing = true
    defer { isFollowing = false }
    if let wanted {
      table.selectRowIndexes([wanted], byExtendingSelection: false)
      table.scrollRowToVisible(wanted)
    } else {
      table.deselectAll(nil)
    }
  }

  func numberOfRows(in tableView: NSTableView) -> Int { ids.count }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let model, ids.indices.contains(row) else { return nil }
    return GestureListCell(ids[row], model, width: column?.width ?? contentSize.width) {
      [weak self] cell in
      guard let self else { return }
      let row = table.row(for: cell)
      if row >= 0 { table.noteHeightOfRows(withIndexesChanged: [row]) }
    }
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !isFollowing, let model else { return }
    let row = table.selectedRow
    model.state.selection = ids.indices.contains(row) ? ids[row] : nil
  }

  /// The summaries wrap at the width the list has.
  override func layout() {
    super.layout()
    var changed = IndexSet()
    table.enumerateAvailableRowViews { rowView, row in
      if let cell = rowView.view(atColumn: 0) as? GestureListCell,
        cell.wrap(at: cell.bounds.width)
      {
        changed.insert(row)
      }
    }
    if !changed.isEmpty { table.noteHeightOfRows(withIndexesChanged: changed) }
  }

  // Dragged into order.

  func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int)
    -> (any NSPasteboardWriting)?
  {
    let item = NSPasteboardItem()
    item.setString(String(row), forType: Self.rowType)
    return item
  }

  func tableView(
    _ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
    proposedDropOperation operation: NSTableView.DropOperation
  ) -> NSDragOperation {
    operation == .above ? .move : []
  }

  func tableView(
    _ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
    dropOperation: NSTableView.DropOperation
  ) -> Bool {
    guard let source = info.draggingPasteboard.string(forType: Self.rowType).flatMap(Int.init)
    else { return false }
    model?.move(from: source, to: row)
    return true
  }
}

/// A table that hands ⌫ on: its rows can be deleted.
private final class KeyedTableView: NSTableView {
  var onDelete: (@MainActor () -> Void)?

  override func keyDown(with event: NSEvent) {
    let delete = [NSDeleteCharacter, NSDeleteFunctionKey].compactMap(UnicodeScalar.init)
    if let key = event.charactersIgnoringModifiers?.unicodeScalars.first, delete.contains(key),
      selectedRow >= 0
    {
      onDelete?()
    } else {
      super.keyDown(with: event)
    }
  }
}

/// A gesture in the list: its switch, its title, and what it does, with a
/// sign when something about it needs attention. It follows its gesture by
/// itself, wherever that is in the list.
private final class GestureListCell: NSTableCellView {
  private let summary = Label(frame: .zero)
  private let highlight = CALayer()
  /// What stands beside the text: the margins, the checkbox, the sign.
  private static let beside: CGFloat = 8 + 22 + 8 + 8 + 18 + 8

  convenience init(
    _ id: GestureRow.ID, _ model: GesturesModel, width: CGFloat,
    heightChanged: @escaping @MainActor (GestureListCell) -> Void
  ) {
    self.init(frame: .zero)
    wantsLayer = true
    highlight.opacity = 0
    layer?.addSublayer(highlight)

    let enabled = Checkbox(
      "",
      Bound(
        get: { model.row(id)?.gesture.isEnabled ?? false },
        set: { isOn in
          model.edit(id) { $0.gesture.isEnabled = isOn }
          model.state.gestureSwitched(id, on: isOn)
          model.flashClashes(with: id)
        }))
    enabled.toolTip = "Turn this gesture on or off"
    let title = Label(frame: .zero)
    title.maximumNumberOfLines = 1
    title.lineBreakMode = .byTruncatingTail
    summary.font = TextStyle.description.font
    summary.textColor = .secondaryLabelColor
    let sign = NSImageView()
    sign.image = NSImage(
      systemSymbolName: "exclamationmark.triangle.fill",
      accessibilityDescription: "Needs attention")
    sign.symbolConfiguration = .init(textStyle: .body)
    sign.contentTintColor = .systemOrange
    sign.toolTip = "Needs attention: select it to see why"
    sign.fixedWidth()
    let text = VStack(spacing: 2) {
      title
      summary
    }
    text.setHuggingPriority(.init(1), for: .horizontal)
    let content = HStack(spacing: 8, insets: .init(horizontal: 8, vertical: 6)) {
      enabled
      text
      sign
    }
    addSubview(content)
    content.pin(to: self)
    wrap(at: width)

    observe { cell in
      guard let gesture = model.row(id)?.gesture else { return }
      if title.stringValue != gesture.title { title.stringValue = gesture.title }
      title.setAccessibilityLabel(gesture.spokenTitle)
      // Which gesture, said: every row's switch is otherwise just a checkbox.
      enabled.setAccessibilityLabel("Enable \(gesture.spokenTitle)")
      // In full, like every summary: the row grows rather than cut it.
      if cell.summary.stringValue != gesture.summary {
        cell.summary.stringValue = gesture.summary
        cell.summary.invalidateIntrinsicContentSize()
        heightChanged(cell)
      }
      text.alphaValue = gesture.isEnabled ? 1 : 0.5
      sign.isHidden = model.warnings(id).isEmpty
    }
    observe { cell in
      // Asked again, it blinks again.
      _ = model.state.flashCount
      cell.flash(model.state.flashing.contains(id))
    }
  }

  /// Wraps the summary for a list `width` wide.
  ///
  /// - Returns: whether that changed anything.
  @discardableResult
  func wrap(at width: CGFloat) -> Bool {
    let wanted = max(60, width - Self.beside)
    guard summary.preferredMaxLayoutWidth != wanted else { return false }
    summary.preferredMaxLayoutWidth = wanted
    summary.invalidateIntrinsicContentSize()
    return true
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    // The whole row, from edge to edge of the list: the table keeps a cell
    // in from its row's sides.
    highlight.frame = superview.map { convert($0.bounds, from: $0) } ?? bounds
    CATransaction.commit()
  }

  override func updateLayer() {
    highlight.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.3).cgColor
  }

  override var wantsUpdateLayer: Bool { true }

  /// "This is the one you now clash with": on and off a few times, then
  /// gone, played by Core Animation.
  private func flash(_ isOn: Bool) {
    highlight.removeAnimation(forKey: "flash")
    highlight.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.3).cgColor
    // Rendered into a file, it is shown lit.
    highlight.opacity = isOn && GestureDiagramContent.isFrozen ? 1 : 0
    guard isOn, !GestureDiagramContent.isFrozen else { return }
    let blink = CAKeyframeAnimation(keyPath: "opacity")
    blink.values = [0, 1, 0, 1, 0, 1, 1, 0]
    blink.keyTimes = [0, 0.11, 0.22, 0.33, 0.44, 0.55, 0.8, 1]
    blink.duration = SettingsViewState.flashDuration
    highlight.add(blink, forKey: "flash")
  }
}

// MARK: - Detail

/// Beside the list: the selected gesture's editor, made anew for another
/// gesture (its own form, scrolled to its top, its fields its own), or what
/// to do where there is none.
private final class GestureDetail: NSView {
  private enum Shown: Equatable {
    case editor(GestureRow.ID)
    case noGestures
    case noSelection
  }

  private var shown: Shown?

  convenience init(_ model: GesturesModel) {
    self.init(frame: .zero)
    setContentHuggingPriority(.init(1), for: .horizontal)
    widthAnchor.constraint(greaterThanOrEqualToConstant: 380).isActive = true
    observe { view in
      let rows = model.settings.rows
      let wanted: Shown =
        if let id = model.state.selection, rows.contains(where: { $0.id == id }) {
          .editor(id)
        } else {
          rows.isEmpty ? .noGestures : .noSelection
        }
      guard wanted != view.shown else { return }
      view.shown = wanted
      for subview in view.subviews { subview.removeFromSuperview() }
      let content: NSView =
        switch wanted {
        case .editor(let id): GestureEditor(id, model)
        case .noGestures:
          Unavailable(
            "No Gestures",
            "A gesture moves or resizes the window under the pointer while you hold its keys.",
            action: Button("Add Gesture") { model.add() })
        case .noSelection:
          Unavailable("No Gesture Selected", "Select a gesture to see it played and change it.")
        }
      view.addSubview(content)
      content.pin(to: view)
    }
  }
}

/// What a place says while it has nothing to show: a sign, what is
/// missing, and what to do about it.
private final class Unavailable: NSView {
  convenience init(_ title: String, _ description: String, action: NSView? = nil) {
    self.init(frame: .zero)
    let sign = NSImageView()
    sign.image = NSImage(
      systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: nil)
    sign.symbolConfiguration = .init(textStyle: .largeTitle, scale: .large)
    sign.contentTintColor = .secondaryLabelColor
    let heading = Label(title, alignment: .center)
    heading.font = .preferredFont(forTextStyle: .title2).bold
    let stack = VStack(spacing: 8, alignment: .centerX) {
      sign
      heading
      Label(description, colour: .secondaryLabelColor, alignment: .center)
      if let action { action }
    }
    addSubview(stack)
    stack.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
    ])
  }
}

extension NSFont {
  fileprivate var bold: NSFont { NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask) }
}
