import KVFKit
import SwiftUI

// MARK: - Barnastøða

/// Four digits, on buttons of its own: the system's keyboard covers the whole screen.
private struct CodeEntry: View {
    let title: String
    let message: String?
    let entered: (String) -> Void

    @State private var digits = ""
    @FocusState private var focus: String?

    private static let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]]

    var body: some View {
        VStack(spacing: 36) {
            Text(title).font(.system(size: 46, weight: .bold)).multilineTextAlignment(.center)
            HStack(spacing: 30) {
                ForEach(0..<4, id: \.self) { index in
                    Circle().fill(.white.opacity(index < digits.count ? 1 : 0.2)).frame(width: 28, height: 28)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(digits.count) av 4 tølum skrivað")
            // Kept when empty, so the buttons stay where they are.
            Text(message ?? " ").font(.system(size: 28)).foregroundStyle(.secondary)
            VStack(spacing: 24) {
                ForEach(Self.rows, id: \.self) { row in
                    HStack(spacing: 24) { ForEach(row, id: \.self) { key($0) } }
                }
                HStack(spacing: 24) {
                    Color.clear.frame(width: 150, height: 1)
                    key("0")
                    Button { digits = String(digits.dropLast()) } label: {
                        Image(systemName: "delete.left").frame(width: 70)
                    }
                    .frame(width: 150)
                    .accessibilityLabel("Strika")
                }
            }
            .focusSection()
        }
        .defaultFocus($focus, "5")
        .task { focus = "5" }
    }

    private func key(_ digit: String) -> some View {
        Button {
            guard digits.count < 4 else { return }
            digits += digit
            guard digits.count == 4 else { return }
            let code = digits
            Task {
                // Long enough to see the last dot fill.
                try? await Task.sleep(for: .milliseconds(200))
                digits = ""
                entered(code)
            }
        } label: {
            Text(digit).font(.system(size: 38, weight: .semibold)).frame(width: 70)
        }
        .frame(width: 150)
        .focused($focus, equals: digit)
    }
}

/// Choosing a code: twice, so that a slip does not lock anyone out.
struct NewCodeScreen: View {
    let done: (String) -> Void

    @State private var first: String?
    @State private var differed = false

    var body: some View {
        CodeEntry(
            title: first == nil ? "Vel eina kotu við fýra tølum" : "Skriva kotuna einaferð afturat",
            message: differed ? "Koturnar vóru ikki eins. Byrja av nýggjum."
                : "Gloym hana ikki: Annars má appin strikast og leggjast inn aftur."
        ) { code in
            if first == nil {
                (first, differed) = (code, false)
            } else if first == code {
                done(code)
            } else {
                (first, differed) = (nil, true)
            }
        }
        .modifier(CodeBackdrop())
    }
}

struct CodeScreen: View {
    let accepted: () -> Void

    @State private var child = ChildMode.shared
    @State private var wrong = false

    var body: some View {
        CodeEntry(
            title: "Skriva kotuna",
            message: child.blockedUntil != nil ? "Ov nógvar skeivar kotur. Bíða 30 sekund og royn so aftur."
                : wrong ? "Kotan er skeiv." : nil
        ) { code in
            wrong = !child.accepts(code)
            if !wrong { accepted() }
        }
        .modifier(CodeBackdrop())
    }
}

/// A full-screen cover is see-through on tvOS unless it brings its own backdrop.
private struct CodeBackdrop: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pageBackground.ignoresSafeArea())
    }
}

/// For the grown-up: the code, and then what to change.
struct ParentScreen: View {
    let done: () -> Void

    @State private var unlocked = false
    @FocusState private var focused: Bool

    var body: some View {
        if unlocked {
            VStack(spacing: 30) {
                Text("Barnastøða").font(.system(size: 46, weight: .bold)).padding(.bottom, 20)
                Button { Router.shared.leaveChildMode(); done() } label: { row("Sløkk barnastøðu") }
                    .focused($focused)
                ForEach([15, 30, 60], id: \.self) { minutes in
                    Button { allow(minutes) } label: { row("Loyv \(minutes) minuttir afturat") }
                }
                Button { allow(nil) } label: { row("Loyv uttan tíðarmark") }
            }
            .task { focused = true }
            .modifier(CodeBackdrop())
        } else {
            CodeScreen { unlocked = true }
        }
    }

    private func row(_ title: String) -> some View { Text(title).frame(width: 620) }

    private func allow(_ minutes: Int?) {
        ChildMode.shared.change { $0.allow(minutes: minutes) }
        done()
    }
}

/// What stands where Stillingar otherwise is.
struct LockedView: View {
    @State private var child = ChildMode.shared
    @State private var unlocking = false

    var body: some View {
        VStack(spacing: 30) {
            Image(systemName: "lock.fill").font(.system(size: 80, weight: .light))
            Text("Barnastøða er tendrað").font(.title2.weight(.semibold))
            Text(remaining).foregroundStyle(.secondary)
            Button("Lat upp við kotu") { unlocking = true }.padding(.top, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pageBackground.ignoresSafeArea())
        .fullScreenCover(isPresented: $unlocking) { ParentScreen { unlocking = false } }
    }

    private var remaining: String {
        guard let left = child.lock.left else { return "Bara VIT er at síggja." }
        return left <= 0 ? "Tíðin er úti." : "\(Int((left / 60).rounded(.up))) min. eftir at hyggja."
    }
}

/// In the player, when the time the grown-up allowed has been used.
struct TimeUpScreen: View {
    let resume: () -> Void

    @State private var unlocking = false

    var body: some View {
        if unlocking {
            ParentScreen(done: resume).onExitCommand { unlocking = false }
        } else {
            VStack(spacing: 30) {
                Image(systemName: "hourglass.bottomhalf.filled").font(.system(size: 90, weight: .light))
                Text("Nú er tíðin úti").font(.system(size: 60, weight: .heavy))
                Text("Tú kanst hyggja víðari eina aðru ferð.").font(.system(size: 32)).foregroundStyle(.secondary)
                Button("Lat upp við kotu") { unlocking = true }.padding(.top, 20)
            }
        }
    }
}

/// The part of Stillingar where it is turned on.
struct ChildModeSettings: View {
    @State private var child = ChildMode.shared
    @State private var creating: Creating?
    @State private var changing = false

    private enum Creating: Identifiable {
        case toTurnOn, toReplace
        var id: Self { self }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("Barnastøða").font(.title3.weight(.semibold))
            Text("Bara VIT er at síggja, og ein kota við fýra tølum skal til at sleppa út aftur. Kotan læsir ikki aðrar appir.")
                .foregroundStyle(.secondary)
            VStack(spacing: 20) {
                Button { child.lock.code == nil ? creating = .toTurnOn : Router.shared.enterChildMode() } label: {
                    row("Tendra barnastøðu", symbol: "lock")
                }
                Menu {
                    ForEach([nil, 15, 30, 45, 60, 90], id: \.self) { minutes in
                        Button { child.change { $0.limit = minutes } } label: {
                            if minutes == child.lock.limit {
                                Label(title(minutes), systemImage: "checkmark")
                            } else {
                                Text(title(minutes))
                            }
                        }
                    }
                } label: {
                    row("Tíðarmark", value: title(child.lock.limit))
                }
                if child.lock.code != nil {
                    Button { changing = true } label: { row("Broyt kotuna", symbol: "number") }
                }
            }
            .focusSection()
        }
        .fullScreenCover(item: $creating) { purpose in
            NewCodeScreen { code in
                child.change { $0.code = code }
                creating = nil
                if purpose == .toTurnOn { Router.shared.enterChildMode() }
            }
        }
        .fullScreenCover(isPresented: $changing) { ChangeCode { changing = false } }
    }

    private func title(_ minutes: Int?) -> String { minutes.map { "\($0) minuttir" } ?? "Einki" }

    private func row(_ title: String, value: String? = nil, symbol: String? = nil) -> some View {
        HStack(spacing: 24) {
            Text(title)
            Spacer()
            if let value { Text(value).foregroundStyle(.secondary) }
            if let symbol { Image(systemName: symbol).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The old code first.
private struct ChangeCode: View {
    let done: () -> Void
    @State private var known = false

    var body: some View {
        if known {
            NewCodeScreen { code in
                ChildMode.shared.change { $0.code = code }
                done()
            }
        } else {
            CodeScreen { known = true }
        }
    }
}
