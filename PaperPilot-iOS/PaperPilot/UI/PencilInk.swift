import SwiftUI
import PencilKit

// MARK: Apple's pencil (PencilKit)
//
// Writing on notes and in the scratchpad uses PencilKit: Apple Pencil pressure and
// tilt, low latency, palm rejection, and Apple's own tool palette (pen, pencil,
// marker, eraser, lasso, ruler). These drawings stay on this device, one file per
// surface. Handwriting made on the website or Android is still shown underneath,
// read-only; it is not changed from here.

/// Saved PencilKit drawings, one file per surface ("note-12-p3", "q-501").
enum PencilStore {
    /// Width that scratchpad drawings are stored at, so they keep their place when
    /// the sheet changes size.
    static let referenceWidth: CGFloat = 1000
    /// Active signed-in user ID so PencilKit drawings stay isolated per account.
    static var userID: Int = 0

    private static var rootFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("PencilInk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var folder: URL {
        let sub = userID > 0 ? "u-\(userID)" : "anon"
        let dir = rootFolder.appendingPathComponent(sub, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Removes all saved PencilKit drawings for [uid] and any legacy unscoped files in PencilInk/.
    static func purgeUser(_ uid: Int) {
        let fm = FileManager.default
        if uid > 0 {
            try? fm.removeItem(at: rootFolder.appendingPathComponent("u-\(uid)", isDirectory: true))
        }
        try? fm.removeItem(at: rootFolder.appendingPathComponent("anon", isDirectory: true))
        if let items = try? fm.contentsOfDirectory(at: rootFolder, includingPropertiesForKeys: nil) {
            for item in items where item.pathExtension == "drawing" {
                try? fm.removeItem(at: item)
            }
        }
    }

    private static func file(_ key: String) -> URL {
        let safe = String(key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
        return folder.appendingPathComponent(safe + ".drawing")
    }

    static func load(_ key: String) -> PKDrawing {
        guard let data = try? Data(contentsOf: file(key)), let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    static func save(_ key: String, _ drawing: PKDrawing) {
        let url = file(key)
        if drawing.strokes.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? drawing.dataRepresentation().write(to: url, options: .atomic)
    }
}

/// One tool palette for the whole app; every canvas listens to it, so the chosen
/// tool follows you from page to page.
@MainActor
final class PencilPicker: ObservableObject {
    static let shared = PencilPicker()
    let picker = PKToolPicker()
    /// The canvas written on last, for Undo and Redo buttons.
    weak var lastCanvas: PKCanvasView?
    /// The board written on last, so normalized boards preserve undo across layout passes.
    weak var lastBoard: PencilBoard?

    func attach(_ canvas: PKCanvasView) {
        picker.addObserver(canvas)
    }

    func detach(_ canvas: PKCanvasView) {
        if lastCanvas === canvas || canvas.isFirstResponder {
            picker.setVisible(false, forFirstResponder: canvas)
            if canvas.isFirstResponder { canvas.resignFirstResponder() }
        }
        picker.removeObserver(canvas)
        if lastCanvas === canvas {
            lastCanvas = nil
            lastBoard = nil
        }
    }

    /// Shows the palette for [canvas] (and makes it the one being written on), or hides it.
    /// Scopes `colorUserInterfaceStyle` strictly to the canvas actively presenting the palette.
    func show(_ visible: Bool, for canvas: PKCanvasView, dark: Bool? = nil) {
        if visible, let dark {
            picker.colorUserInterfaceStyle = dark ? .dark : .light
        }
        picker.setVisible(visible, forFirstResponder: canvas)
        if visible {
            canvas.becomeFirstResponder()
            lastCanvas = canvas
        } else if canvas.isFirstResponder {
            canvas.resignFirstResponder()
        }
    }

    func hideActive() {
        if let canvas = lastCanvas {
            picker.setVisible(false, forFirstResponder: canvas)
            if canvas.isFirstResponder { canvas.resignFirstResponder() }
        }
        lastCanvas = nil
        lastBoard = nil
    }

    func undo() {
        if let board = lastBoard, board.undo() { return }
        lastCanvas?.undoManager?.undo()
    }

    func redo() {
        if let board = lastBoard, board.redo() { return }
        lastCanvas?.undoManager?.redo()
    }
}

/// A PencilKit canvas that loads and saves its drawing by key.
/// - normalized: stored at `PencilStore.referenceWidth` and scaled to the view's width
///   (the scratchpad). Off for note pages, whose overlay is already in page points.
final class PencilBoard: UIView, PKCanvasViewDelegate {
    let canvas = PKCanvasView()
    let key: String
    let normalized: Bool
    var onChange: (() -> Void)?

    private var stored: PKDrawing
    private var undoStack: [PKDrawing] = []
    private var redoStack: [PKDrawing] = []
    private static let maxUndoDepth = 50
    private var shownWidth: CGFloat = 0
    private var applying = false
    private var saveTask: DispatchWorkItem?

    init(key: String, normalized: Bool) {
        self.key = key
        self.normalized = normalized
        self.stored = PencilStore.load(key)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.isScrollEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.delegate = self
        canvas.tool = PKInkingTool(.pen, color: UIColor(red: 0.11, green: 0.31, blue: 0.85, alpha: 1), width: 3)
        addSubview(canvas)
        if !normalized {
            applying = true
            canvas.drawing = stored
            applying = false
        }
        Task { @MainActor in PencilPicker.shared.attach(self.canvas) }
    }

    required init?(coder: NSCoder) {
        return nil
    }

    /// A finger writes too (and the page under it stops scrolling while it does).
    var writing = false {
        didSet { applyInput() }
    }

    /// Apple Pencil writes even when `writing` is off; fingers keep scrolling the page.
    var pencilAlwaysWrites = false {
        didSet { applyInput() }
    }

    private func applyInput() {
        let on = writing || pencilAlwaysWrites
        canvas.isUserInteractionEnabled = on
        canvas.drawingGestureRecognizer.isEnabled = on
        canvas.drawingPolicy = writing ? .anyInput : .pencilOnly
        // Note pages keep two-finger scrolling, so only question pages hold the page still.
        lockScrolling(writing && pencilAlwaysWrites)
    }

    /// The scroll views (and page swipers) this board sits in. While a finger writes
    /// they hold still; the Pencil never scrolls them.
    private var lockedScrolls: [(UIScrollView, Bool)] = []

    private func lockScrolling(_ lock: Bool) {
        if lock {
            guard lockedScrolls.isEmpty else { return }
            var v = superview
            while let view = v {
                if let sv = view as? UIScrollView {
                    lockedScrolls.append((sv, sv.isScrollEnabled))
                    sv.isScrollEnabled = false
                }
                v = view.superview
            }
        } else {
            for (sv, was) in lockedScrolls { sv.isScrollEnabled = was }
            lockedScrolls = []
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, pencilAlwaysWrites else { return }
        // Pencil touches are for writing: only fingers move the page.
        var v = superview
        while let view = v {
            if let sv = view as? UIScrollView {
                sv.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            }
            v = view.superview
        }
        if writing { lockScrolling(true) }  // pencilAlwaysWrites is on here
    }

    private func applyStoredToCanvas() {
        applying = true
        if normalized {
            let k = shownWidth > 0 ? (shownWidth / PencilStore.referenceWidth) : 1
            canvas.drawing = stored.transformed(using: CGAffineTransform(scaleX: k, y: k))
        } else {
            canvas.drawing = stored
        }
        applying = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if canvas.frame != bounds { canvas.frame = bounds }
        if canvas.contentSize != bounds.size { canvas.contentSize = bounds.size }
        guard normalized, bounds.width > 0, abs(bounds.width - shownWidth) > 0.5 else { return }
        shownWidth = bounds.width
        // Re-project normalized drawing for the new width; undoStack/redoStack live in
        // normalized coordinates so layout passes and rotations never wipe undo history.
        applyStoredToCanvas()
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        if applying { return }
        let previous = stored
        if normalized {
            guard shownWidth > 0 else { return }
            let k = PencilStore.referenceWidth / shownWidth
            stored = canvasView.drawing.transformed(using: CGAffineTransform(scaleX: k, y: k))
        } else {
            stored = canvasView.drawing
        }
        undoStack.append(previous)
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
        redoStack.removeAll()
        Task { @MainActor [weak self] in
            PencilPicker.shared.lastCanvas = canvasView
            PencilPicker.shared.lastBoard = self
        }
        onChange?()
        scheduleSave()
    }

    @discardableResult
    func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(stored)
        stored = previous
        applyStoredToCanvas()
        onChange?()
        scheduleSave()
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(stored)
        stored = next
        applyStoredToCanvas()
        onChange?()
        scheduleSave()
        return true
    }

    var isEmpty: Bool { stored.strokes.isEmpty }

    func clear() {
        if !stored.strokes.isEmpty {
            undoStack.append(stored)
            if undoStack.count > Self.maxUndoDepth {
                undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
            }
            redoStack.removeAll()
        }
        applying = true
        canvas.drawing = PKDrawing()
        applying = false
        stored = PKDrawing()
        onChange?()
        saveNow()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        PencilStore.save(key, stored)
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        let c = canvas
        if newWindow == nil {
            lockScrolling(false)
            saveNow()
            Task { @MainActor in PencilPicker.shared.detach(c) }
        } else {
            Task { @MainActor in PencilPicker.shared.attach(c) }
        }
    }
}

/// Undo / Redo / palette controls for a PencilKit surface.
final class PencilController: ObservableObject {
    weak var board: PencilBoard?
    @Published var empty = true

    @MainActor func undo() {
        if board?.undo() == true { return }
        board?.canvas.undoManager?.undo()
    }
    @MainActor func redo() {
        if board?.redo() == true { return }
        board?.canvas.undoManager?.redo()
    }
    @MainActor func clear() {
        board?.clear()
        empty = true
    }
}

/// A PencilKit surface in SwiftUI (the question page and its working space).
/// Apple Pencil always writes here; `writing` lets a finger write too.
struct PencilSurface: UIViewRepresentable {
    let key: String
    let dark: Bool
    @ObservedObject var controller: PencilController
    var writing = false
    /// Show Apple's tool palette while `writing` is on.
    var showsPalette = false

    func makeUIView(context: Context) -> PencilBoard {
        let board = PencilBoard(key: key, normalized: true)
        board.pencilAlwaysWrites = true
        board.writing = writing
        board.canvas.overrideUserInterfaceStyle = dark ? .dark : .light
        let ctl = controller
        board.onChange = { [weak board] in ctl.empty = board?.isEmpty ?? true }
        controller.board = board
        Task { @MainActor in
            ctl.empty = board.isEmpty
        }
        return board
    }

    func updateUIView(_ board: PencilBoard, context: Context) {
        board.canvas.overrideUserInterfaceStyle = dark ? .dark : .light
        if board.writing != writing { board.writing = writing }
        let wantPalette = writing && showsPalette
        Task { @MainActor in
            if wantPalette {
                PencilPicker.shared.show(true, for: board.canvas, dark: dark)
            } else if board.canvas.isFirstResponder {
                PencilPicker.shared.show(false, for: board.canvas)
            }
        }
    }

    static func dismantleUIView(_ board: PencilBoard, coordinator: ()) {
        board.saveNow()
        let c = board.canvas
        Task { @MainActor in PencilPicker.shared.show(false, for: c) }
    }
}

/// A note page's handwriting: the synced ink (read-only) under this device's PencilKit drawing.
final class PencilPageOverlay: UIView {
    let shared: InkView
    let board: PencilBoard

    init(shared: InkView, key: String) {
        self.shared = shared
        self.board = PencilBoard(key: key, normalized: false)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        shared.drawingEnabled = false
        addSubview(shared)
        addSubview(board)
        // PDF pages are white paper: keep ink colours as drawn.
        board.canvas.overrideUserInterfaceStyle = .light
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shared.frame = bounds
        board.frame = bounds
    }

    var writing = false {
        didSet {
            board.writing = writing
            isUserInteractionEnabled = writing
        }
    }
}
