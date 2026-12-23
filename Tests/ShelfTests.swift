import AppKit
import ImageIO
import SwiftUI
@main enum ShelfTests {
  @MainActor static func main() {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory); var fails = 0
    @MainActor func ok(_ c: Bool, _ n: String) { print(c ? "pass" : "FAIL", n); if !c { fails += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    let fm = FileManager.default, dir = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
    try? fm.removeItem(at: dir); try! fm.createDirectory(at: dir.appendingPathComponent("b/inner"), withIntermediateDirectories: true)
    func image(_ n: String, _ w: Int, _ h: Int, type: String, clear: Bool = false, noise: Bool = true, orientation: Int = 1) -> URL {
      let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      let p = c.data!.bindMemory(to: UInt32.self, capacity: w*h); var s: UInt32 = 7
      for i in 0..<w*h { s = s &* 1664525 &+ 1013904223; p[i] = clear && i % w < w/2 ? 0 : (0xFF000000 | (noise ? (s >> 8) : 0x336699)) }
      let u = dir.appendingPathComponent(n), d = CGImageDestinationCreateWithURL(u as CFURL, type as CFString, 1, nil)!
      CGImageDestinationAddImage(d, c.makeImage()!, [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary); CGImageDestinationFinalize(d); return u }
    func info(_ u: URL) -> (Int, Int, String) { let s = CGImageSourceCreateWithURL(u as CFURL, nil)!; let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as! [CFString: Any]; return (p[kCGImagePropertyPixelWidth] as! Int, p[kCGImagePropertyPixelHeight] as! Int, CGImageSourceGetType(s)! as String) }
    func sh(_ a: [String]) -> String { let p = Process(); p.executableURL = URL(fileURLWithPath: a[0]); p.arguments = Array(a.dropFirst()); let o = Pipe(); p.standardOutput = o; try! p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self) }
    Task { @MainActor in
      let photo = image("photo.jpg", 3000, 2000, type: "public.jpeg", orientation: 6), shot = image("shot.png", 1200, 800, type: "public.png"), logo = image("logo.png", 2400, 1200, type: "public.png", clear: true), tiny = image("tiny.jpg", 40, 40, type: "public.jpeg", noise: false)
      let text = dir.appendingPathComponent("a note.txt"), text2 = dir.appendingPathComponent("b/a note.txt"); try! "one".write(to: text, atomically: true, encoding: .utf8); try! "two".write(to: text2, atomically: true, encoding: .utf8); try! "x".write(to: dir.appendingPathComponent("b/inner/deep.txt"), atomically: true, encoding: .utf8)
      let hash = sh(["/usr/bin/shasum", photo.path])
      do { var r = try ShelfTools.shrink(photo)!; var i = info(r); ok(i.0 == 1365 && i.1 == 2048 && i.2 == "public.jpeg" && r.lastPathComponent == "photo small.jpg", "photo shrinks, upright \(i)")
        r = try ShelfTools.shrink(shot)!; ok(info(r).2 == "public.jpeg", "opaque PNG becomes JPEG"); r = try ShelfTools.shrink(logo)!; i = info(r); ok(i.2 == "public.png" && i.0 == 2048, "transparent PNG stays PNG")
        ok(try ShelfTools.shrink(r) == nil, "already small is left alone")
        r = try ShelfTools.convert(logo, to: .jpeg); ok(info(r).0 == 2400, "convert keeps the size"); let rep = NSBitmapImageRep(data: try Data(contentsOf: r))!; ok(rep.colorAt(x: 5, y: 5)!.redComponent > 0.97, "transparency becomes white in JPEG")
        r = try ShelfTools.convert(photo, to: .heic); ok(info(r).2 == "public.heic", "HEIC"); r = try ShelfTools.convert(photo, to: .png); ok(info(r).2 == "public.png" && info(r).0 == 2000, "PNG")
        r = try ShelfTools.zip([text, text2, dir.appendingPathComponent("b")]); let l = sh(["/usr/bin/unzip", "-Z1", r.path]).split(separator: "\n").map(String.init); ok(r.lastPathComponent == "Archive.zip" && Set(l).isSuperset(of: ["a note.txt", "a note 2.txt", "b/inner/deep.txt"]) && !l.contains { $0.contains("MACOSX") }, "zips same names and folders \(l)")
        ok(try fm.contentsOfDirectory(atPath: r.deletingLastPathComponent().path) == ["Archive.zip"], "cleans up after zipping"); r = try ShelfTools.zip([text]); ok(r.lastPathComponent == "a note.zip", "one file keeps its name")
      } catch { ok(false, "\(error)") }
      let before = try! fm.contentsOfDirectory(atPath: ShelfTools.folder.path).count
      do { _ = try ShelfTools.zip([text, dir.appendingPathComponent("gone.txt")]); ok(false, "missing file") } catch { ok((error as? ShelfTools.Problem)?.message == "Couldn’t find gone.txt", "missing file is named") }
      ok(try! fm.contentsOfDirectory(atPath: ShelfTools.folder.path).count == before, "failed zip leaves nothing"); ok(sh(["/usr/bin/shasum", photo.path]) == hash, "original untouched")
      ShelfTools.removeOldResults(); ok(try! fm.contentsOfDirectory(atPath: ShelfTools.folder.path).count == before, "recent results stay"); ShelfTools.removeOldResults(before: .distantFuture); ok(try! fm.contentsOfDirectory(atPath: ShelfTools.folder.path).isEmpty, "old results go")
      ok(!ShelfTools.isImage(URL(fileURLWithPath: "/a.gif")) && !ShelfTools.isImage(URL(fileURLWithPath: "/a.pdf")) && !ShelfTools.isImage(URL(string: "https://x.com/a.png")!), "GIF, PDF, and links aren't offered")
      // real clicks through the real panel
      let d = AppDelegate(), p = d.presentation, s = d.shelf; p.isVisible = true; d.createPanel(); d.pointerTimer?.invalidate(); let w = d.panel!; w.alphaValue = 0; w.ignoresMouseEvents = true
      let link = URL(string: "https://www.figma.com/file")!; let all = [photo, text, logo, link].map { $0.isFileURL ? $0.standardizedFileURL : $0 }
      d.setDashboardExpanded(true); d.setUtility(.shelf); s.add(all); await wait(1.5)
      @MainActor func find(_ v: NSView) -> ShelfTracker.TrackingView? { (v as? ShelfTracker.TrackingView) ?? v.subviews.lazy.compactMap(find).first }
      guard let t = find(w.contentView!) else { ok(false, "tracker exists"); exit(1) }
      ok(t.bounds.height >= 60 && t.bounds.width >= 396, "tracker covers the strip \(t.bounds)")
      @MainActor func pt(_ i: Int, _ dx: CGFloat = 50, _ y: CGFloat = 30) -> NSPoint { t.convert(NSPoint(x: CGFloat(i)*92+dx, y: y), to: nil) }
      @MainActor func ev(_ k: NSEvent.EventType, _ q: NSPoint, _ f: NSEvent.ModifierFlags = []) { d.pointerLocation = { w.convertPoint(toScreen: q) }; w.sendEvent(NSEvent.mouseEvent(with: k, location: q, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
      @MainActor func click(_ q: NSPoint, _ f: NSEvent.ModifierFlags = []) async { ev(.leftMouseDown, q, f); ev(.leftMouseUp, q, f); await wait(0.1) }
      @MainActor func drag(_ a: NSPoint, _ b: NSPoint, _ f: NSEvent.ModifierFlags = []) async { ev(.leftMouseDown, a, f); for k in 1...6 { let c = CGFloat(k)/6; ev(.leftMouseDragged, NSPoint(x: a.x+(b.x-a.x)*c, y: a.y+(b.y-a.y)*c), f) }; ev(.leftMouseUp, b, f); await wait(0.1) }
      @MainActor func sel(_ i: [Int]) -> Bool { s.selection == Set(i.map { all[$0] }) }
      await click(pt(0)); ok(sel([0]), "click selects"); await click(pt(2), .command); ok(sel([0,2]), "Command-click adds"); await click(pt(0), .command); ok(sel([2]), "Command-click removes")
      await click(pt(0)); await click(pt(2), .shift); ok(sel([0,1,2]), "Shift-click selects a range"); await click(pt(1)); ok(sel([1]), "click narrows to one"); await click(pt(1)); ok(sel([]), "clicking it again deselects")
      await drag(pt(0), pt(2, 20)); ok(sel([0,1,2]) && stubDrags.isEmpty, "dragging across selects"); await drag(pt(1), NSPoint(x: pt(1).x, y: pt(1).y - 40)); ok(stubDrags == [3], "dragging a selection takes all of it"); stubDrags = []
      await click(pt(1)); await click(pt(1)); await drag(pt(1), NSPoint(x: pt(1).x+6, y: pt(1).y - 40)); ok(stubDrags == [1] && sel([1]), "dragging down takes one file"); stubDrags = []
      await drag(pt(0), pt(0, 90), .command); ok(sel([0,1]), "Command-drag adds"); await drag(pt(1), NSPoint(x: pt(1).x+60, y: pt(1).y)); ok(stubDrags == [2], "a selection can be dragged any way"); stubDrags = []
      await click(pt(0, 90)); ok(sel([]), "clicking a gap clears");
      await click(pt(1)); s.remove(s.selection); await wait(0.2); ok(!s.items.contains(all[1]) && s.items.count == 3 && s.selection.isEmpty, "remove takes off the selection")
      s.select([all[0]]); s.shrink(); ok(s.activity == "Shrinking…", "shows progress"); while s.activity != nil { await wait(0.05) }; ok(s.items.count == 4 && s.selection == [s.items.last!] && s.items.last!.lastPathComponent == "photo small.jpg", "result is added and selected"); await wait(0.6); ok(s.details[s.items.last!]?.size != nil && s.details[s.items.last!]?.thumbnail != nil, "size and preview load")
      s.add([tiny]); s.select([tiny.standardizedFileURL]); s.convert(to: .jpeg); await wait(0.5); ok(s.problem == "Already JPEG", "says when there's nothing to do"); s.select([]); ok(s.files.count == 4 && s.images.count == 4, "nothing selected means everything"); s.clear(); ok(s.items.isEmpty && s.details.isEmpty, "clear")
      // paste, copy, open
      let pb = NSPasteboard(name: .init("matchisland.test.\(getpid())")); defer { pb.releaseGlobally() }
      @MainActor func put(_ x: String) { pb.clearContents(); pb.setString(x, forType: .string) }
      put("  Dear team,\nline two"); s.paste(from: pb); ok(s.items.count == 1 && s.name(of: s.items[0]) == "Dear team," && s.selection == [s.items[0]], "text pastes and is selected"); s.paste(from: pb); ok(s.items.count == 1, "same text isn't added twice"); ok(s.files.isEmpty && s.images.isEmpty, "text isn't offered Zip")
      put("https://example.com/a"); s.paste(from: pb); ok(s.items.last?.host == "example.com" && s.texts.count == 1, "link pastes as a link"); put("see https://example.com now"); s.paste(from: pb); ok(s.texts.count == 2, "sentence with a link stays text")
      pb.clearContents(); pb.writeObjects([text as NSURL]); s.paste(from: pb); ok(s.items.last == text.standardizedFileURL, "file pastes as a file")
      pb.clearContents(); pb.setData(try! Data(contentsOf: logo), forType: .png); s.paste(from: pb); ok(s.items.last?.lastPathComponent == "Pasted image.png" && s.images.count == 1 && info(s.items.last!).0 == 2400, "image pastes as a file")
      pb.clearContents(); let cnt = s.items.count; s.paste(from: pb); ok(s.items.count == cnt && s.problem == "Nothing to paste", "empty clipboard says so")
      s.copy(Array(s.items.prefix(1)), to: pb); ok(pb.string(forType: .string) == "  Dear team,\nline two", "text copies exactly"); s.copy([s.items[0], s.items[3]], to: pb); ok(pb.pasteboardItems?.count == 2, "mixed items copy together"); s.copy([text.standardizedFileURL], to: pb); if case .urls(let u)? = IslandShelf.content(of: pb) { ok(u.first?.lastPathComponent == "a note.txt", "files copy as files") } else { ok(false, "files copy as files") }
      var opened: [URL] = []; s.openURL = { opened.append($0); return true }; s.select([]); await wait(0.3)
      @MainActor func dbl(_ q: NSPoint) async { d.pointerLocation = { w.convertPoint(toScreen: q) }; for c in 1...2 { for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(NSEvent.mouseEvent(with: k, location: q, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: c, pressure: 1)!) } }; await wait(0.1) }
      let t2 = find(w.contentView!)!; await dbl(t2.convert(NSPoint(x: 92+40, y: 30), to: nil)); ok(opened.map(\.host) == ["example.com"], "double-click opens"); await dbl(t2.convert(NSPoint(x: 78, y: 30), to: nil)); ok(opened.count == 2 && (try? String(contentsOf: opened[1], encoding: .utf8)) == "  Dear team,\nline two", "text opens as a file")
      s.openURL = { _ in true }; s.add([dir.appendingPathComponent("gone.txt")]); s.open([s.items.last!]); ok(s.problem == "Couldn’t find gone.txt", "missing file is named when opening")
      s.select([s.items[0]]); ok(t2.makeMenu().items.map(\.title) == ["Open", "Copy", "", "Remove from Shelf"], "text menu"); s.select([text.standardizedFileURL]); ok(t2.makeMenu().items.map(\.title) == ["Open", "Show in Finder", "Copy", "", "Remove from Shelf"], "file menu"); s.select([]); ok(t2.makeMenu().items.map(\.title) == ["Paste"], "empty spot menu")
      // ranges
      s.clear(); let L = (0..<6).map { URL(string: "https://e\($0).com")! }; s.add(L); @MainActor func S(_ i: [Int]) -> Set<URL> { Set(i.map { L[$0] }) }
      s.select([L[0]]); s.extendSelection(to: L[4]); s.extendSelection(to: L[1]); ok(s.selection == S([0,1]), "Shift-click shrinks a range"); s.select([L[3]]); s.extendSelection(to: L[5]); s.extendSelection(to: L[1]); ok(s.selection == S([1,2,3]), "range flips around its start")
      s.select([L[0]]); s.toggle(L[2]); s.extendSelection(to: L[4]); s.extendSelection(to: L[3]); ok(s.selection == S([0,2,3]), "earlier Command-clicks survive")
      s.select([]); await wait(0.6); let t3 = find(w.contentView!)!; @MainActor func at(_ i: Int) -> NSPoint { t3.convert(NSPoint(x: CGFloat(i)*92+44, y: 30), to: nil) }
      await drag(at(2), at(5)); await click(at(3), .shift); ok(s.selection == S([2,3]), "Shift-click shrinks a drag selection"); await drag(at(5), at(2)); s.select([]); await drag(at(5), at(2)); await click(at(4), .shift); ok(s.selection == S([4,5]), "and one made right to left")
      // hover copy
      s.select(S([2,4])); ok(s.group(for: L[4]) == [L[2], L[4]] && s.group(for: L[3]) == [L[3]], "copy button takes the selection or one item")
      let mine = NSPasteboard(name: .init("mi.shl")); @MainActor func move(_ q: NSPoint) { t3.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: q, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
      @MainActor func corner(_ i: Int) -> NSPoint { t3.convert(NSPoint(x: CGFloat(i)*92+74, y: 14), to: nil) }
      s.select([]); await wait(0.2); move(at(3)); ok(s.hovered == L[3], "pointer shows the button"); await wait(0.3); await click(corner(3)); ok(s.copied == [L[3]] && s.selection.isEmpty && mine.string(forType: .URL) != nil, "its button copies without selecting")
      s.select(S([2,4])); move(at(4)); await wait(0.3); await click(corner(4)); ok(s.copied == S([2,4]) && s.selection == S([2,4]) && mine.pasteboardItems?.count == 2, "on a selection it copies everything selected"); t3.mouseExited(with: NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!); ok(s.hovered == nil, "leaving hides it"); mine.releaseGlobally()
      s.copy(s.selectedItems, to: pb); ok(s.copied == S([2,4]) && pb.pasteboardItems?.count == 2, "several items copy together, with confirmation"); await wait(1.7); ok(s.copied.isEmpty, "confirmation fades")
      // saving
      let store = dir.appendingPathComponent("store/shelf.json"); let one = IslandShelf(); one.restore(from: store); one.add([photo, link]); one.add(.text("secret plan")); let mv = dir.appendingPathComponent("move me.txt"); try! "m".write(to: mv, atomically: true, encoding: .utf8); let del = dir.appendingPathComponent("delete me.txt"); try! "d".write(to: del, atomically: true, encoding: .utf8); one.add([mv, del]); await wait(1.5)
      ok((try? fm.attributesOfItem(atPath: store.path)[.posixPermissions] as? Int) == 0o600, "saved privately"); let mv2 = dir.appendingPathComponent("b/moved.txt"); try! fm.moveItem(at: mv, to: mv2); try! fm.removeItem(at: del)
      let two = IslandShelf(); two.restore(from: store); ok(two.items.count == 4 && two.items[0] == photo.standardizedFileURL && two.items[1] == link && two.name(of: two.items[2]) == "secret plan" && two.items[3].lastPathComponent == "moved.txt", "comes back in order, follows a moved file, drops a deleted one"); ok(two.details[two.items[0]]?.thumbnail != nil && two.details[two.items[0]]?.size != nil, "previews come back")
      two.clear(); two.save(); let three = IslandShelf(); three.restore(from: store); ok(three.items.isEmpty, "cleared stays cleared"); try! Data("junk".utf8).write(to: store); three.restore(from: store); ok(three.items.isEmpty, "damaged file is ignored")
      let keepMe = try! ShelfTools.save(text: "k"), dropMe = try! ShelfTools.save(text: "d"); ShelfTools.removeOldResults(except: [keepMe.standardizedFileURL], before: .distantFuture); ok(fm.fileExists(atPath: keepMe.path) && !fm.fileExists(atPath: dropMe.path), "files on the Shelf aren't cleaned up")
      // clipboard history, on a private pasteboard
      let h = ClipboardHistory(pasteboard: pb); put("before"); h.setEnabled(true); let q = h.shelf; await wait(0.8); ok(q.items.isEmpty, "earlier copies aren't recorded")
      @MainActor func cp(_ f: () -> Void) async { f(); await wait(0.75) }
      await cp { put("one") }; await cp { put("two") }; ok(q.items.map(q.name) == ["two", "one"], "newest first"); await cp { put("one") }; ok(q.items.map(q.name) == ["one", "two"], "copying again moves it up")
      await cp { pb.clearContents(); pb.setString("hunter2", forType: .string); pb.setString("", forType: .init("org.nspasteboard.ConcealedType")) }; ok(q.items.count == 2, "passwords are skipped"); await cp { q.copy([q.items[1]], to: pb) }; ok(q.items.map(q.name) == ["one", "two"], "copying from the island doesn't reorder")
      await cp { pb.clearContents(); pb.setData(try! Data(contentsOf: logo), forType: .png) }; await wait(1); let im = q.items[0]; ok(ShelfTools.isClipboardImage(im), "image recorded"); s.clear(); s.keep([im, q.items[1]], from: q); ok(s.items.count == 2 && !ShelfTools.isClipboardImage(s.items[0]) && s.texts.values.contains("one"), "Keep makes lasting copies")
      await cp { pb.clearContents(); pb.writeObjects([photo as NSURL, text as NSURL]) }; for k in 0..<9 { await cp { put("n\(k)") } }
      ok(q.items.count == 11 && q.items.suffix(2).map(\.lastPathComponent) == ["photo.jpg", "a note.txt"], "keeps 10 copies, counting several files as one"); ok(!fm.fileExists(atPath: im.path) && fm.fileExists(atPath: s.items[0].path), "old images are deleted, kept ones stay")
      h.setEnabled(false); ok(q.items.isEmpty, "turning it off forgets everything"); await cp { put("later") }; ok(q.items.isEmpty, "and stops recording")
      let keys = ShelfShortcuts { _ in }; keys.active = [.paste, .copy]; let on = keys.active; keys.active = []; ok(on == [.paste, .copy] && keys.active.isEmpty, "shortcuts claim and release"); s.clear(); ok(s.texts.isEmpty, "clear forgets text")
      w.orderOut(nil); try? fm.removeItem(at: dir); print("failures:", fails); exit(Int32(fails)) }
    app.run()
  }
}
@MainActor var stubDrags: [Int] = []
