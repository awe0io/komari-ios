import UIKit

// 终端视图：画面交给 VTTerminalViewport（libghostty-vt），这里管键盘、快捷键栏、滚动、粘贴和选择文字。
// 输入处理移植自 T3 Code（https://github.com/pingdotgg/t3code，MIT 许可）的 T3TerminalView.swift：
// 隐藏输入框里垫一个零宽字符，按住删除能一直删；中文、韩文输入法组字时按差量发送。

/// 外接键盘：输入框是第一响应者时，iPadOS 可能先吃掉按键，用高优先级的快捷键先截下来。
enum TerminalKeyEncoder {
    private static let controlInputs = "abcdefghijklmnopqrstuvwxyz@[\\]^_-? "

    static func keyCommands(action: Selector) -> [UIKeyCommand] {
        var commands: [UIKeyCommand] = []
        let special = [
            UIKeyCommand.inputEscape, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow,
            UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, "\t",
        ]
        for input in special {
            commands.append(command(input, [], action))
        }
        commands.append(command("\t", .shift, action))
        for character in controlInputs {
            commands.append(command(String(character), .control, action))
            commands.append(command(String(character), [.control, .shift], action))
        }
        return commands
    }

    private static func command(_ input: String, _ modifiers: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    static func sequence(input: String, modifiers: UIKeyModifierFlags, applicationCursor: Bool) -> String? {
        switch input {
        case UIKeyCommand.inputEscape: return "\u{1B}"
        case UIKeyCommand.inputUpArrow: return arrow("A", applicationCursor)
        case UIKeyCommand.inputDownArrow: return arrow("B", applicationCursor)
        case UIKeyCommand.inputRightArrow: return arrow("C", applicationCursor)
        case UIKeyCommand.inputLeftArrow: return arrow("D", applicationCursor)
        case "\t": return modifiers.contains(.shift) ? "\u{1B}[Z" : "\t"
        default: break
        }
        guard modifiers.contains(.control), let scalar = input.lowercased().unicodeScalars.first else { return nil }
        return control(scalar)
    }

    /// vim、less 打开“应用光标”模式时方向键是 ESC O A，平时是 ESC [ A。
    static func arrow(_ letter: String, _ applicationCursor: Bool) -> String {
        (applicationCursor ? "\u{1B}O" : "\u{1B}[") + letter
    }

    /// Ctrl + 字符对应的控制字符（Ctrl+C → 0x03）。
    static func control(_ scalar: Unicode.Scalar) -> String? {
        switch scalar {
        case "a"..."z": return UnicodeScalar(scalar.value - 96).map(String.init)
        case "A"..."Z": return UnicodeScalar(scalar.value - 64).map(String.init)
        case " ", "@": return "\u{00}"
        case "[": return "\u{1B}"
        case "\\": return "\u{1C}"
        case "]": return "\u{1D}"
        case "^": return "\u{1E}"
        case "_", "-": return "\u{1F}"
        case "?": return "\u{7F}"
        default: return nil
        }
    }
}

/// 看不见的输入框，负责弹键盘、接输入法。
private final class TerminalInputField: UITextField {
    var onDeleteBackward: (() -> Void)?
    var onKey: ((String, UIKeyModifierFlags) -> Void)?
    var onPaste: (() -> Void)?

    private static let hardwareKeyCommands = TerminalKeyEncoder.keyCommands(action: #selector(handleKeyCommand(_:)))

    // 输入法组字时方向键、Tab、Esc 是选候选词的，不截
    override var keyCommands: [UIKeyCommand]? {
        markedTextRange == nil ? Self.hardwareKeyCommands : nil
    }

    override func deleteBackward() {
        // 光标后面还留着字时，删掉垫底的零宽字符会让差量算错，干脆不动
        if markedTextRange == nil, let selection = selectedTextRange, selection.isEmpty,
           text?.hasPrefix(GhosttyTerminalView.inputSentinel) == true,
           offset(from: beginningOfDocument, to: selection.start) == 1,
           offset(from: selection.start, to: endOfDocument) > 0 {
            return
        }
        if markedTextRange == nil, !hasText {
            onDeleteBackward?()
        }
        super.deleteBackward()
    }

    // 系统粘贴单独走，好包上括号粘贴
    override func paste(_ sender: Any?) {
        if markedTextRange != nil {
            unmarkText()
            sendActions(for: .editingChanged)
        }
        onPaste?()
    }

    @objc private func handleKeyCommand(_ command: UIKeyCommand) {
        guard let input = command.input else { return }
        onKey?(input, command.modifierFlags)
    }
}

/// 键盘上面一排快捷键：Esc、Ctrl（按一下锁住，下一个字符变成控制字符）、Tab、方向键和几个常用符号，最右边收起键盘。
private final class TerminalKeyBar: UIInputView {
    enum Key {
        case escape, control, tab, up, down, left, right, dismiss
        case text(String)
    }

    var onKey: ((Key) -> Void)?
    private var controlButton: UIButton?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 48), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        autoresizingMask = .flexibleWidth

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        let keys: [(Key, String?, String?, String)] = [
            (.escape, "Esc", nil, "Esc"),
            (.control, "Ctrl", nil, "Control，按一下后下一个字符变成控制字符"),
            (.tab, "Tab", nil, "Tab"),
            (.left, nil, "arrow.left", "左"),
            (.up, nil, "arrow.up", "上"),
            (.down, nil, "arrow.down", "下"),
            (.right, nil, "arrow.right", "右"),
            (.text("|"), "|", nil, "竖线"),
            (.text("~"), "~", nil, "波浪号"),
            (.text("/"), "/", nil, "斜杠"),
            (.text("-"), "-", nil, "减号"),
        ]
        for (key, title, symbol, label) in keys {
            let button = Self.button(title: title, symbol: symbol, label: label) { [weak self] in self?.onKey?(key) }
            if case .control = key { controlButton = button }
            stack.addArrangedSubview(button)
        }

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let dismiss = Self.button(title: nil, symbol: "keyboard.chevron.compact.down", label: "收起键盘") { [weak self] in
            self?.onKey?(.dismiss)
        }
        dismiss.translatesAutoresizingMaskIntoConstraints = false

        addSubview(scroll)
        addSubview(dismiss)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: dismiss.leadingAnchor, constant: -6),
            dismiss.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            dismiss.centerYAnchor.constraint(equalTo: centerYAnchor),

            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 48)
    }

    func setControl(_ on: Bool) {
        guard let controlButton else { return }
        controlButton.configuration = Self.configuration(title: "Ctrl", symbol: nil, selected: on)
        controlButton.accessibilityValue = on ? "已按下" : nil
    }

    private static func button(title: String?, symbol: String?, label: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(configuration: configuration(title: title, symbol: symbol, selected: false),
                              primaryAction: UIAction { _ in
                                  UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                  action()
                              })
        button.accessibilityLabel = label
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        return button
    }

    private static func configuration(title: String?, symbol: String?, selected: Bool) -> UIButton.Configuration {
        var configuration: UIButton.Configuration = selected ? .filled() : .gray()
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        if let title {
            var text = AttributedString(title)
            text.font = .monospacedSystemFont(ofSize: 15, weight: .medium)
            configuration.attributedTitle = text
        }
        if let symbol {
            configuration.image = UIImage(systemName: symbol,
                                          withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        }
        if !selected { configuration.baseForegroundColor = .label }
        return configuration
    }
}

final class GhosttyTerminalView: UIView, UITextFieldDelegate, UIEditMenuInteractionDelegate {
    /// 用户敲的键、终端自己的应答，原样发给 PTY。
    var onInput: ((Data) -> Void)?
    /// 按视图大小算出来的行列数变了。
    var onResize: ((Int, Int) -> Void)?

    // 按住删除时，前面没字了键盘就不再连删，所以输入框里一直垫一个零宽字符；删掉它就发 DEL 再补回来
    fileprivate static let inputSentinel = "\u{200B}"
    /// 字号：双指捏合调整，记在本机，下次打开终端还是这个大小
    private static let fontSizeKey = "terminalFontSize"
    private static let defaultFontSize: CGFloat = 13
    private static let fontSizeRange: ClosedRange<CGFloat> = 9...24
    private static let foreground = "#E6E6E6"
    private static let background = "#000000"

    private let viewport = VTTerminalViewport()
    private let inputField = TerminalInputField()
    private let keyBar = TerminalKeyBar()
    private let tapGesture = UITapGestureRecognizer()
    private let panGesture = UIPanGestureRecognizer()
    private let menuGesture = UILongPressGestureRecognizer()
    private let pinchGesture = UIPinchGestureRecognizer()
    private var fontSize: CGFloat = {
        let saved = CGFloat(UserDefaults.standard.double(forKey: GhosttyTerminalView.fontSizeKey))
        return saved > 0 ? min(max(saved, fontSizeRange.lowerBound), fontSizeRange.upperBound) : defaultFontSize
    }()
    private var pinchStartSize: CGFloat = 0
    private lazy var menuInteraction = UIEditMenuInteraction(delegate: self)

    private var lastSize = CGSize.zero
    private var lastScale: CGFloat = 0
    private var lastGrid: (cols: Int, rows: Int)?
    private var surfaceFailed = false
    /// 终端还没建好（视图还没排版）时收到的输出，建好后一次喂进去。
    private var pendingOutput = Data()
    private var sentInput = ""
    private var pendingScroll: CGFloat = 0
    private var menuText: String?
    private var controlLatched = false {
        didSet { keyBar.setControl(controlLatched) }
    }

    private var font: UIFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        contentScaleFactor = traitCollection.displayScale

        viewport.onReply = { [weak self] reply in self?.onInput?(reply) }
        viewport.backgroundColor = .black
        viewport.clipsToBounds = true
        viewport.contentScaleFactor = contentScaleFactor
        viewport.translatesAutoresizingMaskIntoConstraints = false
        viewport.isAccessibilityElement = true
        viewport.accessibilityLabel = "终端"
        viewport.accessibilityTraits = .allowsDirectInteraction
        // VoiceOver 用户读不到画出来的字：给两个操作，朗读和选择当前屏幕的内容
        viewport.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "朗读屏幕内容") { [weak self] _ in
                guard let text = self?.screenText() else { return false }
                UIAccessibility.post(notification: .announcement, argument: text)
                return true
            },
            UIAccessibilityCustomAction(name: "选择文字") { [weak self] _ in
                guard let self, let text = self.screenText() else { return false }
                self.presentSelection(text)
                return true
            },
        ]

        inputField.delegate = self
        inputField.backgroundColor = .clear
        inputField.textColor = .clear
        inputField.tintColor = .clear
        inputField.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        inputField.autocorrectionType = .no
        inputField.autocapitalizationType = .none
        inputField.spellCheckingType = .no
        inputField.smartDashesType = .no
        inputField.smartQuotesType = .no
        inputField.smartInsertDeleteType = .no
        inputField.keyboardType = .default
        inputField.keyboardAppearance = .dark
        inputField.returnKeyType = .default
        inputField.enablesReturnKeyAutomatically = false
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputField.alpha = 0.02
        inputField.isAccessibilityElement = false
        inputField.accessibilityElementsHidden = true
        inputField.inputAccessoryView = keyBar
        inputField.addTarget(self, action: #selector(editingDidBegin), for: .editingDidBegin)
        inputField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)
        inputField.onDeleteBackward = { [weak self] in self?.send("\u{7F}") }
        inputField.onKey = { [weak self] input, modifiers in
            guard let self, let sequence = TerminalKeyEncoder.sequence(
                input: input, modifiers: modifiers, applicationCursor: viewport.applicationCursor) else { return }
            send(sequence)
            resetInputField()
        }
        inputField.onPaste = { [weak self] in self?.pasteFromClipboard() }
        keyBar.onKey = { [weak self] key in self?.handle(key) }

        tapGesture.addTarget(self, action: #selector(handleTap))
        panGesture.addTarget(self, action: #selector(handlePan(_:)))
        panGesture.maximumNumberOfTouches = 1
        panGesture.cancelsTouchesInView = false
        menuGesture.addTarget(self, action: #selector(handleLongPress(_:)))
        pinchGesture.addTarget(self, action: #selector(handlePinch(_:)))
        tapGesture.require(toFail: menuGesture)
        viewport.addGestureRecognizer(tapGesture)
        viewport.addGestureRecognizer(panGesture)
        viewport.addGestureRecognizer(menuGesture)
        viewport.addGestureRecognizer(pinchGesture)
        viewport.addInteraction(menuInteraction)

        addSubview(viewport)
        addSubview(inputField)
        NSLayoutConstraint.activate([
            viewport.leadingAnchor.constraint(equalTo: leadingAnchor),
            viewport.trailingAnchor.constraint(equalTo: trailingAnchor),
            viewport.topAnchor.constraint(equalTo: topAnchor),
            viewport.bottomAnchor.constraint(equalTo: bottomAnchor),
            inputField.trailingAnchor.constraint(equalTo: trailingAnchor),
            inputField.topAnchor.constraint(equalTo: bottomAnchor, constant: 8),
            inputField.widthAnchor.constraint(equalToConstant: 1),
            inputField.heightAnchor.constraint(equalToConstant: 1),
        ])
        resetInputField()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        viewport.reset()
    }

    // MARK: - 输出

    /// 面板发来的输出。
    func feed(_ bytes: ArraySlice<UInt8>) {
        let data = Data(bytes)
        guard viewport.hasTerminal else {
            pendingOutput.append(data)
            // 一直建不起来时别无限攒着
            if pendingOutput.count > 1 << 20 { pendingOutput.removeFirst(pendingOutput.count - (1 << 20)) }
            createSurfaceIfPossible()
            return
        }
        viewport.feed(data)
    }

    func focus() {
        guard window != nil else { return }
        inputField.becomeFirstResponder()
    }

    // MARK: - 排版

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = traitCollection.displayScale
        if contentScaleFactor != scale { contentScaleFactor = scale }
        if !viewport.hasTerminal { createSurfaceIfPossible() }
        let size = viewport.bounds.size
        guard size != lastSize || contentScaleFactor != lastScale else { return }
        lastSize = size
        lastScale = contentScaleFactor
        resizeSurface()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.focus() }
    }

    private func createSurfaceIfPossible() {
        guard !viewport.hasTerminal, !surfaceFailed, viewport.bounds.width > 0, viewport.bounds.height > 0 else { return }
        guard viewport.start() else {
            surfaceFailed = true
            return
        }
        viewport.applyTheme(foreground: Self.foreground, background: Self.background, config: "")
        resizeSurface()
        if !pendingOutput.isEmpty {
            viewport.feed(pendingOutput)
            pendingOutput = Data()
        }
    }

    private func resizeSurface() {
        guard viewport.hasTerminal else { return }
        let grid = viewport.resize(font: font, scale: max(contentScaleFactor, 1), sharedGrid: [])
        guard lastGrid?.cols != grid.cols || lastGrid?.rows != grid.rows else { return }
        lastGrid = grid
        onResize?(grid.cols, grid.rows)
    }

    // MARK: - 输入

    private func send(_ text: String) {
        guard !text.isEmpty else { return }
        // 和 Ghostty 一样，敲键就回到最底下
        viewport.scrollToBottom()
        onInput?(Data(text.utf8))
    }

    private func handle(_ key: TerminalKeyBar.Key) {
        let cursor = viewport.applicationCursor
        switch key {
        case .escape: send("\u{1B}")
        case .tab: send("\t")
        case .up: send(TerminalKeyEncoder.arrow("A", cursor))
        case .down: send(TerminalKeyEncoder.arrow("B", cursor))
        case .right: send(TerminalKeyEncoder.arrow("C", cursor))
        case .left: send(TerminalKeyEncoder.arrow("D", cursor))
        case .control:
            controlLatched.toggle()
            return
        case .text(let text): sendTyped(text)
        case .dismiss:
            inputField.resignFirstResponder()
        }
        controlLatched = false
    }

    /// 键盘敲进来的字符。Ctrl 锁着时第一个字符变成控制字符。
    private func sendTyped(_ text: String) {
        if controlLatched, let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1,
           let control = TerminalKeyEncoder.control(scalar) {
            controlLatched = false
            send(control)
            return
        }
        // 锁着 Ctrl 敲了没有对应控制字符的（中文、emoji、多个字），原样发出去并松开 Ctrl，不然一直锁着
        controlLatched = false
        send(text)
    }

    /// 当前屏幕上的字，空屏返回 nil。
    private func screenText() -> String? {
        viewport.viewportText().flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
        }
    }

    func textFieldDidChangeSelection(_ textField: UITextField) {
        // 空格键当触控板能把光标挪到零宽字符前面，挪回来
        guard textField.markedTextRange == nil,
              textField.text?.hasPrefix(Self.inputSentinel) == true,
              let selection = textField.selectedTextRange,
              let afterSentinel = textField.position(from: textField.beginningOfDocument, offset: 1),
              textField.compare(selection.start, to: afterSentinel) == .orderedAscending
        else { return }
        let end = textField.compare(selection.end, to: afterSentinel) == .orderedAscending ? afterSentinel : selection.end
        textField.selectedTextRange = textField.textRange(from: afterSentinel, to: end)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        // 组字时的回车是确认候选词，不是回车键
        guard textField.markedTextRange == nil else { return false }
        controlLatched = false
        send("\r")
        resetInputField()
        return false
    }

    @objc private func editingDidBegin() {
        resetInputField()
    }

    // 韩文等输入法会替换光标前已经上屏的字，所以记住发过的内容，每次只发“退格若干 + 新后缀”。
    // 按 Unicode 标量比，不按字符：泰文、印地文的附加符号会并进前一个字。
    @objc private func editingChanged() {
        guard inputField.markedTextRange == nil else { return }
        let text = inputField.text ?? ""
        let field = text.unicodeScalars
        let sent = sentInput.unicodeScalars
        let common = zip(field, sent).prefix { $0.0 == $0.1 }.count
        let removed = sent.count - common
        var added = String(String.UnicodeScalarView(field.dropFirst(common)))
        if added == "\n" || added == "\r\n" { added = "\r" }
        if removed > 0 { send(String(repeating: "\u{7F}", count: removed)) }
        if !added.isEmpty { sendTyped(added) }
        sentInput = text
        if text.isEmpty || text.last?.isWhitespace == true || controlLatched {
            resetInputField()
        } else if text.count > 64 {
            let last = Self.inputSentinel + String(text.suffix(1))
            inputField.text = last
            sentInput = last
        }
    }

    private func resetInputField() {
        inputField.text = Self.inputSentinel
        sentInput = Self.inputSentinel
    }

    private func pasteFromClipboard() {
        guard var text = UIPasteboard.general.string, !text.isEmpty else { return }
        text = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        if viewport.bracketedPaste {
            // 内容里的结束标记去掉，免得被当成粘贴结束、后面的字当命令执行
            text = "\u{1B}[200~" + text.replacingOccurrences(of: "\u{1B}[201~", with: "") + "\u{1B}[201~"
        }
        send(text)
    }

    // MARK: - 手势

    @objc private func handleTap() {
        focus()
    }

    /// 上下拖：程序要鼠标时发滚轮，全屏程序（less、vim）发方向键，平时翻回滚记录。
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard viewport.hasTerminal else { return }
        switch gesture.state {
        case .began:
            pendingScroll = 0
        case .changed:
            let step = max(fontSize * 1.15, 18)
            let total = pendingScroll + gesture.translation(in: viewport).y
            let rows = Int(total / step)
            pendingScroll = total - CGFloat(rows) * step
            if rows != 0, let input = viewport.scrollInput(rows: -rows, at: gesture.location(in: viewport)) {
                onInput?(input)
            }
        default:
            pendingScroll = 0
        }
        gesture.setTranslation(.zero, in: viewport)
    }

    /// 双指捏合调字号：按整数点数一档一档变，每变一档重排一次行列；松手记住。
    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStartSize = fontSize
        case .changed:
            let target = (pinchStartSize * gesture.scale).rounded()
            let size = min(max(target, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
            guard size != fontSize else { return }
            fontSize = size
            UISelectionFeedbackGenerator().selectionChanged()
            resizeSurface()
        case .ended:
            UserDefaults.standard.set(Double(fontSize), forKey: Self.fontSizeKey)
        default:
            break
        }
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        // 记下按下那一刻的屏幕内容，菜单开着时输出还在继续
        menuText = screenText()
        guard menuText != nil || UIPasteboard.general.hasStrings else { return }
        menuInteraction.presentEditMenu(with: UIEditMenuConfiguration(
            identifier: nil, sourcePoint: gesture.location(in: viewport)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        var children: [UIMenuElement] = []
        if UIPasteboard.general.hasStrings {
            children.append(UIAction(title: "粘贴", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in
                self?.pasteFromClipboard()
            })
        }
        if let text = menuText {
            children.append(UIAction(title: "选择文字", image: UIImage(systemName: "text.cursor")) { [weak self] _ in
                self?.presentSelection(text)
            })
        }
        return children.isEmpty ? nil : UIMenu(children: children)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(UIResponderStandardEditActions.paste(_:)) { return UIPasteboard.general.hasStrings }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        pasteFromClipboard()
    }

    private func presentSelection(_ text: String) {
        var responder: UIResponder? = self
        while let current = responder, !(current is UIViewController) { responder = current.next }
        guard let presenter = responder as? UIViewController, presenter.presentedViewController == nil else { return }
        inputField.resignFirstResponder()
        let controller = TerminalTextViewController(text: text)
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .pageSheet
        presenter.present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

/// 长按“选择文字”：把当前屏幕的内容放进可选的文本框，自由选择拷贝，网址点了能打开。
private final class TerminalTextViewController: UIViewController {
    private let text: String

    init(text: String) {
        self.text = text
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "选择文字"
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "全部拷贝", style: .plain, target: self, action: #selector(copyAll))

        let textView = UITextView()
        textView.text = text
        textView.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.textColor = .label
        textView.backgroundColor = .systemBackground
        textView.isEditable = false
        textView.isSelectable = true
        textView.dataDetectorTypes = .link
        textView.accessibilityLabel = "终端内容"
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    @objc private func copyAll() {
        UIPasteboard.general.string = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss(animated: !UIAccessibility.isReduceMotionEnabled)
    }
}
