import SwiftUI
import UIKit
import ParsecSDK

final class KeypadStore: ObservableObject {
    @Published var buttons: [KeypadButton] { didSet { save() } }
    @Published var opacity: Double { didSet { save() } }
    @Published var revision = 0
    // Hardware controllers use id 1. Keep touch releases independent.
    private static let touchController: UInt32 = 0
    private var usedGamepad = false
    lazy var input = KeypadInput { [weak self] code, pressed in
        guard code >= KeypadKeys.padBase else {
            CParsec.sendKeyboardMessage(keyCode: code, pressed: pressed)
            return
        }
        let index = code - KeypadKeys.padBase
        self?.usedGamepad = true
        switch index {
        case 0...14:
            CParsec.sendGameControllerButtonMessage(controllerId: KeypadStore.touchController, ParsecGamepadButton(index), pressed: pressed)
        case 15, 16:
            let axis = index == 15 ? GAMEPAD_AXIS_TRIGGERL : GAMEPAD_AXIS_TRIGGERR
            CParsec.sendGameControllerAxisMessage(controllerId: KeypadStore.touchController, axis, pressed ? Int16.max : 0)
        default: break
        }
    }

    func unplug() {
        releaseAll()
        if usedGamepad {
            CParsec.sendGameControllerUnplugMessage(controllerId: Self.touchController)
            usedGamepad = false
        }
    }

    static func starterLayout() -> [KeypadButton] {
        [KeypadButton(label: "W", keys: [26], x: 0.24, y: 0.65),
         KeypadButton(label: "A", keys: [4], x: 0.02, y: 0.95),
         KeypadButton(label: "S", keys: [22], x: 0.24, y: 0.95),
         KeypadButton(label: "D", keys: [7], x: 0.46, y: 0.95),
         KeypadButton(label: "Space", keys: [44], x: 0.98, y: 0.95),
         KeypadButton(label: "Alt + Tab", keys: [226, 43], mode: .tap, x: 0.98, y: 0.02)]
    }

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "keypad.buttons.v1"),
           let saved = try? JSONDecoder().decode([KeypadButton].self, from: data) {
            var ids = Set<UUID>()
            buttons = saved.filter { button in
                button.x.isFinite && button.y.isFinite && !button.keys.isEmpty &&
                button.keys.allSatisfy { code in (KeypadKeys.all + KeypadKeys.pad).contains { $0.code == code } } &&
                ids.insert(button.id).inserted
            }
        } else { buttons = Self.starterLayout() }
        let stored = defaults.object(forKey: "keypad.opacity.v1") as? Double ?? 0.8
        opacity = stored.isFinite ? min(1, max(0.15, stored)) : 0.8
    }

    func save() {
        if let data = try? JSONEncoder().encode(buttons) {
            UserDefaults.standard.set(data, forKey: "keypad.buttons.v1")
        }
        UserDefaults.standard.set(opacity, forKey: "keypad.opacity.v1")
    }

    func releaseAll() { input.releaseAll(); revision += 1 }
    func down(_ button: KeypadButton) { input.down(button); revision += 1 }
    func up(_ button: KeypadButton) { input.up(button); revision += 1 }
}

// UIKit tracking provides immediate down/up, cancellation and independent fingers.
private final class KeypadTouchControl: UIControl {
    var down: () -> Void = {}
    var up: () -> Void = {}
    var cancel: () -> Void = {}
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool { down(); return true }
    override func endTracking(_ touch: UITouch?, with event: UIEvent?) { up() }
    override func cancelTracking(with event: UIEvent?) { cancel() }
    override func accessibilityActivate() -> Bool { down(); up(); return true }
}

private struct KeypadTouchSurface: UIViewRepresentable {
    let label: String
    let down: () -> Void
    let up: () -> Void
    let cancel: () -> Void
    func makeUIView(context: Context) -> KeypadTouchControl {
        let control = KeypadTouchControl()
        control.isAccessibilityElement = true
        control.accessibilityTraits = .button
        control.isExclusiveTouch = false
        return control
    }
    func updateUIView(_ control: KeypadTouchControl, context: Context) {
        control.accessibilityLabel = label
        control.down = down; control.up = up; control.cancel = cancel
    }
}

private struct KeypadGlass: UIViewRepresentable {
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    func makeUIView(context: Context) -> UIVisualEffectView { UIVisualEffectView() }
    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        view.effect = reduceTransparency ? nil : UIBlurEffect(style: .systemUltraThinMaterialDark)
        view.backgroundColor = reduceTransparency ? .darkGray : .clear
    }
}

private struct KeypadGlassStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(KeypadGlass().allowsHitTesting(false))
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(LinearGradient(gradient: Gradient(colors: [.white.opacity(0.65), .white.opacity(0.08), .white.opacity(0.3)]), startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
    }
}

struct KeypadOverlay: View {
    @ObservedObject var store: KeypadStore
    @Binding var visible: Bool
    @Binding var editing: Bool
    @AppStorage("keypad.size.v1") private var keySize: Double = 56
    @State private var selected: KeypadButton?
    @State private var settings = false
    @State private var confirmReset = false
    @State private var dragOrigins: [UUID: CGPoint] = [:]

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Spacer(minLength: 72)
                if editing {
                    Button(action: {
                        store.releaseAll()
                        selected = KeypadButton(label: "", keys: [])
                    }) { Label("Add", systemImage: "plus") }
                    Button(action: { settings = true }) { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Control size and opacity")
                } else {
                    Button(action: { store.releaseAll() }) { Image(systemName: "hand.raised") }
                        .accessibilityLabel("Release all keys")
                }
                Button(action: { store.releaseAll(); editing.toggle() }) {
                    Label(editing ? "Done" : "Edit", systemImage: editing ? "checkmark" : "square.and.pencil")
                }
                Button(action: { store.releaseAll(); editing = false; visible = false }) {
                    Image(systemName: "xmark")
                }.accessibilityLabel("Hide controls")
            }
            .buttonStyle(PlainButtonStyle())
            .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
            .padding(12).modifier(KeypadGlassStyle())
            if editing {
                Text("Drag to move • Tap a key to customize")
                    .font(.caption).foregroundColor(.white)
                    .padding(8).background(Color.black.opacity(0.7)).cornerRadius(8)
                    .allowsHitTesting(false)
            }
            GeometryReader { geometry in
                ZStack {
                    if editing {
                        // Consume empty-space touches while arranging controls, never the host.
                        Color.black.opacity(0.16).contentShape(Rectangle()).onTapGesture { }
                    }
                    ForEach(store.buttons) { button in
                        if editing {
                            visual(button)
                                .contentShape(Rectangle())
                                .onTapGesture { store.releaseAll(); selected = button }
                                .gesture(DragGesture(minimumDistance: 8).onChanged { value in
                                    guard let index = store.buttons.firstIndex(where: { $0.id == button.id }) else { return }
                                    if dragOrigins[button.id] == nil {
                                        dragOrigins[button.id] = CGPoint(x: button.x, y: button.y)
                                    }
                                    guard let origin = dragOrigins[button.id] else { return }
                                    let travel = travelSize(geometry.size)
                                    store.buttons[index].x = Double(min(1, max(0, origin.x + value.translation.width / travel.width)))
                                    store.buttons[index].y = Double(min(1, max(0, origin.y + value.translation.height / travel.height)))
                                }.onEnded { _ in dragOrigins.removeValue(forKey: button.id) })
                                .position(position(button, in: geometry.size))
                        } else {
                            visual(button)
                                .overlay(KeypadTouchSurface(label: "\(button.label), \(button.mode.rawValue)",
                                    down: { store.down(button) }, up: { store.up(button) }, cancel: {
                                        store.input.release(button.id); store.revision += 1
                                    }))
                                .opacity(store.opacity)
                                .position(position(button, in: geometry.size))
                        }
                    }
                    if editing && store.buttons.isEmpty {
                        Text("Tap + Add to create your first control")
                            .foregroundColor(.white).padding().allowsHitTesting(false)
                    }
                }
            }
        }
        .padding(.top, 52).padding(.horizontal, 12).padding(.bottom, 28)
        .sheet(item: $selected) { button in
            KeypadButtonEditor(button: button, isNew: !store.buttons.contains { $0.id == button.id }, save: { updated in
                store.releaseAll()
                if let index = store.buttons.firstIndex(where: { $0.id == updated.id }) {
                    store.buttons[index] = updated
                } else {
                    var placed = updated
                    // Spread new controls instead of hiding them all beneath the same button.
                    let n = store.buttons.count
                    placed.x = Double(n % 4) / 3
                    placed.y = Double((n / 4) % 3) / 2
                    store.buttons.append(placed)
                }
                selected = nil
            }, delete: {
                store.releaseAll(); store.buttons.removeAll { $0.id == button.id }; selected = nil
            })
        }
        .sheet(isPresented: $settings) {
            NavigationView {
                Form {
                    Section(header: Text("Control size")) {
                        Slider(value: $keySize, in: 44...100, step: 2)
                        Text("\(Int(keySize)) points")
                    }
                    Section(header: Text("Control opacity")) {
                        Slider(value: $store.opacity, in: 0.15...1)
                        Text("\(Int(store.opacity * 100))%")
                    }
                    Section(footer: Text("Replaces your custom controls with WASD, Space and Alt + Tab.")) {
                        Button("Restore starter layout") { confirmReset = true }.foregroundColor(.red)
                    }
                }
                .navigationTitle("Controls")
                .navigationBarItems(trailing: Button("Done") { settings = false })
                .alert(isPresented: $confirmReset) {
                    Alert(title: Text("Replace your layout?"), message: Text("Your custom controls will be removed."),
                          primaryButton: .destructive(Text("Restore")) {
                              store.releaseAll(); store.buttons = KeypadStore.starterLayout(); keySize = 56
                          }, secondaryButton: .cancel())
                }
            }.navigationViewStyle(StackNavigationViewStyle())
        }
        .onChange(of: editing) { _ in store.releaseAll(); dragOrigins.removeAll() }
        .onDisappear { store.unplug() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in store.releaseAll() }
    }

    private var diameter: CGFloat { CGFloat(keySize.isFinite ? min(100, max(44, keySize)) : 56) }
    private func travelSize(_ size: CGSize) -> CGSize {
        CGSize(width: max(1, size.width - diameter), height: max(1, size.height - diameter))
    }
    private func position(_ button: KeypadButton, in size: CGSize) -> CGPoint {
        let travel = travelSize(size)
        return CGPoint(x: diameter / 2 + CGFloat(min(1, max(0, button.x))) * travel.width,
                       y: diameter / 2 + CGFloat(min(1, max(0, button.y))) * travel.height)
    }
    private func visual(_ button: KeypadButton) -> some View {
        let active = store.input.active[button.id] != nil
        return VStack(spacing: 3) {
            Text(button.label).font(.system(size: 15, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
            if button.mode == .toggle {
                Image(systemName: active ? "lock.fill" : "lock.open").font(.system(size: 10))
            }
        }
        .padding(4).frame(width: diameter, height: diameter)
        .foregroundColor(.white)
        .background(active ? Color.blue.opacity(0.7) : Color.clear)
        .modifier(KeypadGlassStyle())
    }
}

private struct KeypadButtonEditor: View {
    @Environment(\.presentationMode) var presentation
    @State var button: KeypadButton
    let isNew: Bool
    let save: (KeypadButton) -> Void
    let delete: () -> Void
    @State private var combo = false
    @State private var gamepad = false
    @State private var search = ""
    @State private var customLabel = false
    @State private var confirmDelete = false

    private var chord: String { button.keys.map { KeypadKeys.name($0) }.joined(separator: " + ") }
    private var filteredKeys: [(name: String, code: UInt32)] {
        (gamepad ? KeypadKeys.pad : KeypadKeys.all).filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(chord.isEmpty ? "Choose a key below" : chord)
                        .font(.title3.weight(.semibold)).lineLimit(2)
                    Picker("Input", selection: Binding(get: { gamepad }, set: { next in
                        guard next != gamepad else { return }
                        gamepad = next; button.keys = []; combo = false; search = ""
                        if !customLabel { button.label = "" }
                    })) {
                        Text("Keyboard").tag(false)
                        Text("Gamepad").tag(true)
                    }.pickerStyle(SegmentedPickerStyle())
                    TextField(gamepad ? "Search buttons (e.g. L3, RT)" : "Search keys (e.g. Enter, Ctrl, F5)", text: $search)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                    Picker("Key selection", selection: $combo) {
                        Text("Single key").tag(false)
                        Text("Combo").tag(true)
                    }.pickerStyle(SegmentedPickerStyle())
                    Text(combo ? "Tap keys to add or remove them from the combination." : "Tap a key to replace the current selection.")
                        .font(.caption).foregroundColor(.secondary)
                }.padding()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                            ForEach(filteredKeys, id: \.code) { key in
                                Button(action: {
                                    button.keys = KeypadKeys.select(key.code, in: button.keys, combo: combo)
                                    if !customLabel { button.label = chord }
                                }) {
                                    Text(key.name).font(.system(size: 14, weight: .medium))
                                        .frame(maxWidth: .infinity, minHeight: 46)
                                        .foregroundColor(button.keys.contains(key.code) ? .white : .primary)
                                        .background(button.keys.contains(key.code) ? Color.blue : Color.secondary.opacity(0.12))
                                        .cornerRadius(10)
                                }
                                .buttonStyle(PlainButtonStyle())
                                .accessibilityLabel(key.name)
                                .accessibilityValue(button.keys.contains(key.code) ? "Selected" : "Not selected")
                            }
                        }
                        if filteredKeys.isEmpty { Text("No matching keys. Try a different search.").foregroundColor(.secondary) }
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Button label").font(.headline)
                            TextField("Label", text: Binding(get: { button.label }, set: { button.label = $0; customLabel = true }))
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                            Button("Use key names as label") { customLabel = false; button.label = chord }
                            Text("Press behavior").font(.headline)
                            Picker("Press behavior", selection: $button.mode) {
                                ForEach(KeypadMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(SegmentedPickerStyle())
                            Text("Hold: release when lifted. Toggle: tap again to release. Tap only: one press, even if you keep touching.")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        if !isNew {
                            Button("Delete button") { confirmDelete = true }.foregroundColor(.red)
                                .frame(minHeight: 44)
                        }
                    }.padding()
                }
            }
            .navigationTitle(isNew ? "Add control" : "Edit control")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(leading: Button("Cancel") { presentation.wrappedValue.dismiss() },
                trailing: Button("Save") { save(button) }
                    .disabled(button.keys.isEmpty || button.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            .onAppear {
                gamepad = button.keys.first.map { $0 >= KeypadKeys.padBase } ?? false
                combo = button.keys.count > 1
                customLabel = !button.label.isEmpty && button.label != chord
            }
            .onChange(of: combo) { isCombo in
                if !isCombo, let last = button.keys.last {
                    button.keys = [last]
                    if !customLabel { button.label = chord }
                }
            }
            .alert(isPresented: $confirmDelete) {
                Alert(title: Text("Delete this control?"), primaryButton: .destructive(Text("Delete"), action: delete), secondaryButton: .cancel())
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}
