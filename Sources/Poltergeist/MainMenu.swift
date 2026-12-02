import AppKit

/// The application's main menu.
///
/// A menu bar agent never shows it, but it is still what makes keyboard
/// shortcuts work while one of the app's windows has focus: ⌘Q, ⌘W, ⌘, and —
/// in text fields — ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z are all key equivalents of items in
/// this menu. Without it, none of them do anything.
@MainActor
enum MainMenu {
  static func make(showSettings: Selector, showInspector: Selector, target: AnyObject) -> NSMenu {
    let main = NSMenu()

    let app = NSMenu()
    app.addItem(item("Settings…", showSettings, ",", target: target))
    app.addItem(
      item("Inspector…", showInspector, "i", modifiers: [.command, .option], target: target))
    app.addItem(.separator())
    app.addItem(item("Quit Poltergeist", #selector(NSApplication.terminate(_:)), "q"))
    main.addItem(submenu(app, title: "Poltergeist"))

    let edit = NSMenu(title: "Edit")
    edit.addItem(item("Undo", Selector(("undo:")), "z"))
    edit.addItem(item("Redo", Selector(("redo:")), "z", modifiers: [.command, .shift]))
    edit.addItem(.separator())
    edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
    edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
    edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
    edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
    main.addItem(submenu(edit, title: "Edit"))

    let window = NSMenu(title: "Window")
    window.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
    window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
    main.addItem(submenu(window, title: "Window"))

    return main
  }

  /// A nil target sends the action down the responder chain, which is how the
  /// Edit and Window items reach the focused text field or window.
  private static func item(
    _ title: String, _ action: Selector, _ key: String,
    modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.target = target
    return item
  }

  private static func submenu(_ menu: NSMenu, title: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.submenu = menu
    return item
  }
}
