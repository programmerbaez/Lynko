import SwiftUI
import AppKit

enum DS {
    enum Space {
        static let xs:CGFloat = 4, s:CGFloat = 8, m:CGFloat = 12, l:CGFloat = 16, xl:CGFloat = 24
    }
    enum Radius {
        static let s:CGFloat = 6, m:CGFloat = 10, l:CGFloat = 14
    }
    enum TypeStyle {
        static let page = Font.title2.weight(.semibold)
        static let section = Font.headline
        static let body = Font.body
        static let meta = Font.caption
        static let mono = Font.system(.caption,design:.monospaced)
        static let code = Font.system(.body,design:.monospaced)
        static let count = Font.system(.largeTitle,design:.rounded).weight(.semibold)
    }
    static let accent = Color(nsColor:NSColor(name:nil) { appearance in
        if appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua {
            return NSColor(srgbRed:0.62,green:0.82,blue:1,alpha:1)
        }
        return NSColor(srgbRed:0.04,green:0.34,blue:0.64,alpha:1)
    })
    static let onAccent = Color(nsColor:.textBackgroundColor)
    static let hairline = Color.primary.opacity(0.09)
    static let hover = Color.primary.opacity(0.065)
    static let selection = accent.opacity(0.16)
    static let selected = LinearGradient(colors:[accent,accent.opacity(0.92)],startPoint:.top,endPoint:.bottom)
    static let wash = accent.opacity(0.045)
    static let inset = Color.primary.opacity(0.025)
    static let highlight = Color.white.opacity(0.12)
    static let shadow = Color.black.opacity(0.055)
    static let header:CGFloat = 58
}

struct Row<Control:View>:View {
    let label:String
    let control:Control
    init(_ label:String,@ViewBuilder control:()->Control) {
        self.label = label
        self.control = control()
    }
    var body:some View {
        HStack(spacing:DS.Space.m) {
            Text(label).fixedSize()
            Spacer(minLength:DS.Space.xs)
            control
        }.frame(minHeight:32)
    }
}

struct StatusPill:View {
    let live:Bool
    let port:UInt16
    var compact = false
    var service = ""
    private var state:String {
        if service.isEmpty { return live ? "En ejecución" : "Detenido" }
        return service + (live ? " activo" : " inactivo")
    }
    var body:some View {
        HStack(spacing:DS.Space.xs) {
            LiveDot(live:live)
            if !compact { Text(state) }
            Text(":" + String(port)).font(DS.TypeStyle.mono)
        }.font(DS.TypeStyle.meta.weight(.medium))
            .padding(.horizontal,DS.Space.s).padding(.vertical,DS.Space.xs)
            .background(Capsule().fill((live ? Color.green : Color.primary).opacity(0.1)))
            .accessibilityElement(children:.ignore).accessibilityLabel(Text(state + ", puerto " + String(port)))
            .help(state + " · " + String(port))
    }
}

struct HoverRow:ViewModifier {
    var selected:Bool
    @State private var inside = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content:Content) -> some View {
        content.contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius:DS.Radius.s).fill(selected ? DS.selection : (inside ? DS.hover : .clear)))
            .onHover { value in withAnimation(still ? nil : .easeOut(duration:0.12)) { inside = value } }
    }
}
struct LiveDot:View {
    let live:Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pulse = false
    var body:some View {
        Circle().fill(live ? Color.green : Color.secondary).frame(width:7,height:7)
            .overlay {
                if live && !still {
                    Circle().stroke(Color.green).scaleEffect(pulse ? 1.7 : 1)
                        .opacity(pulse ? 0 : 0.6)
                        .animation(.easeOut(duration:1.6).repeatForever(autoreverses:false),value:pulse)
                        .onAppear { pulse = true }.onDisappear { pulse = false }
                }
            }
    }
}

struct LynkoButton:ButtonStyle {
    enum Kind { case primary, secondary, icon }
    let kind:Kind
    init(_ kind:Kind = .secondary) { self.kind = kind }
    func makeBody(configuration:Configuration) -> some View {
        StyledLabel(configuration:configuration,kind:kind)
    }
    private struct StyledLabel:View {
        let configuration:ButtonStyleConfiguration
        let kind:Kind
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        private var fill:Color {
            if kind == .primary { return DS.accent }
            if hover && enabled { return DS.selection }
            return kind == .icon ? .clear : DS.hover
        }
        var body:some View {
            configuration.label.font(DS.TypeStyle.body.weight(.medium))
                .foregroundColor(kind == .primary ? DS.onAccent : .primary)
                .padding(.horizontal,kind == .icon ? DS.Space.s : DS.Space.m)
                .padding(.vertical,DS.Space.xs).frame(minHeight:27)
                .background(RoundedRectangle(cornerRadius:DS.Radius.s).fill(fill))
                .contentShape(Rectangle()).opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.45)
                .brightness(kind == .primary && enabled && hover ? 0.04 : 0)
                .onHover { hover = $0 }
        }
    }
}
