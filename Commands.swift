import SwiftUI
import AppKit

struct LynkoCommand:Identifiable {
    let id:String
    let title:String
    let hint:String
    let icon:String
    let perform:()->Void
}

struct CommandPalette:View {
    let commands:[LynkoCommand]
    @Binding var presented:Bool
    @State private var search = ""
    @State private var index = 0
    private var results:[LynkoCommand] {
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        return commands.filter { term.isEmpty || ($0.title + " " + $0.hint).localizedCaseInsensitiveContains(term) }
    }
    private func execute(_ item:LynkoCommand) {
        presented = false
        DispatchQueue.main.async { item.perform() }
    }
    private func handle(_ key:String) -> Bool {
        let list = results
        switch key {
        case "cancelOperation:": presented = false
        case "moveUp:": index = max(0,index-1)
        case "moveDown:": index = max(0,min(list.count-1,index+1))
        case "insertNewline:":
            if list.indices.contains(index) { execute(list[index]) }
        default: return false
        }
        return true
    }
    private func entry(_ item:LynkoCommand,selected:Bool) -> some View {
        Button { execute(item) } label: {
            HStack(spacing:DS.Space.m) {
                Image(systemName:item.icon).frame(width:20).foregroundColor(DS.accent)
                Text(item.title).lineLimit(1)
                Spacer()
                Text(item.hint).font(DS.TypeStyle.meta).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
            }.padding(DS.Space.s).modifier(HoverRow(selected:selected))
        }.buttonStyle(.plain)
    }
    var body:some View {
        let items = results
        return VStack(spacing:DS.Space.m) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundColor(.secondary)
                CommandInput(value:$search,handle:handle).frame(height:26)
                Button { presented = false } label: { Image(systemName:"xmark") }
                    .buttonStyle(LynkoButton(.icon)).help("Cerrar (Esc)").keyboardShortcut(.cancelAction)
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        if items.isEmpty { Text("Sin coincidencias").foregroundColor(.secondary).padding() }
                        ForEach(Array(items.enumerated()),id:\.element.id) { i,item in
                            entry(item,selected:i == index).id(i)
                        }
                    }
                }.frame(height:300)
                    .onChange(of:index) { proxy.scrollTo($0) }
                    .onChange(of:search) { _ in index = 0; proxy.scrollTo(0,anchor:.top) }
            }
            Text("↑ ↓  Seleccionar       ↩  Ejecutar       Esc  Cerrar").font(DS.TypeStyle.meta).foregroundColor(.secondary)
        }.padding(DS.Space.l).frame(width:540)
    }
}

// Intercept navigation only while the palette's field editor has focus.
private struct CommandInput:NSViewRepresentable {
    @Binding var value:String
    let handle:(String)->Bool
    final class Coordinator:NSObject,NSTextFieldDelegate {
        var input:CommandInput
        init(_ input:CommandInput) { self.input = input }
        func controlTextDidChange(_ note:Notification) {
            if let field = note.object as? NSTextField { input.value = field.stringValue }
        }
        func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
            input.handle(NSStringFromSelector(selector))
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context:Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.placeholderString = "Buscar sección, proyecto o acción"
        field.delegate = context.coordinator
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }
    func updateNSView(_ field:NSTextField,context:Context) {
        context.coordinator.input = self
    }
}
