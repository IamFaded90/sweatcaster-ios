import Foundation
import CoreFoundation

/// Only builds a view of data returned by a read. No remote UI, expressions,
/// scripts, markup or action URLs are accepted from the service.
struct LabReceiptTable {
    let columns:[String]
    let rows:[[String]]
    struct Sample:Identifiable {
        let id:Int
        let label:String
        let number:Double
    }
    let series:[Int:[Sample]]
    let hasMore:Bool
    private let missing: [[Bool]]
    func spokenValue(_ row:Int, _ column:Int) -> String {
        let value = rows[row][column]
        return missing[row][column] || value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Ingen værdi" : value
    }

    init?(_ output:String) {
        guard output.utf8.count <= 64000 else { return nil }
        let raw = output.trimmingCharacters(in:.whitespacesAndNewlines)
        let json = raw.first == "{" || raw.first == "[" ? raw : String(raw.split(separator:"\n",maxSplits:1).dropFirst().first ?? "")
        guard let value = try? JSONSerialization.jsonObject(with:Data(json.utf8)) else { return nil }
        typealias Row = [String:Any]
        let objects:[Row]
        if let values = value as? [Row] { objects = values }
        else if let record = value as? Row {
            let collections = record.values.compactMap { $0 as? [Row] }
            if collections.count == 1 { objects = collections[0] }
            else if collections.isEmpty { objects = [record] }
            else { return nil }
        } else { return nil }
        guard let first = objects.first else { return nil }
        let subset = Array(objects.prefix(40))
        let keys = first.keys.filter { name in
            !name.isEmpty && name.count <= 48 && !name.contains(where:\.isNewline) &&
            name.range(of:"token|secret|password|authorization|api.?key|cookie",options:[.regularExpression,.caseInsensitive]) == nil &&
            subset.allSatisfy { row in row[name] is String || row[name] is NSNumber || row[name] is NSNull }
        }.sorted()
        let visible = Array(keys.prefix(6))
        guard !visible.isEmpty else { return nil }
        let display = subset.map { row in visible.map { name -> String in
            if let text = row[name] as? String { return text.count > 140 ? String(text.prefix(139))+"…" : text }
            if let n = row[name] as? NSNumber {
                if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "Ja":"Nej" }
                return n.stringValue
            }
            return "–"
        }}
        var values = [Int:[Sample]]()
        if subset.count > 1 {
            let category = visible.firstIndex { key in subset.allSatisfy { $0[key] is String } }
            for (index,key) in visible.enumerated() {
                let samples = subset.enumerated().compactMap { i,row -> Sample? in
                    guard let n = row[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                          n.doubleValue.isFinite, abs(n.doubleValue) < 1e15 else { return nil }
                    let label = category.map { String(display[i][$0].prefix(32)) } ?? ""
                    return Sample(id:i,label:"\(i+1) "+label,number:n.doubleValue)
                }
                if samples.count == subset.count { values[index] = samples }
            }
        }
        columns = visible
        rows = display
        missing = subset.map { row in visible.map { row[$0] is NSNull } }
        series = values
        hasMore = objects.count > subset.count || subset.contains { $0.count > visible.count }
    }
}

#if canImport(SwiftUI) && canImport(Charts)
import SwiftUI
import Charts

struct LabReceiptView:View {
    let output:String
    @State private var selected:Int?
    @State private var selectedBar:String?
    var body:some View {
        if let table = LabReceiptTable(output) {
            VStack(alignment:.leading,spacing:10) {
                if table.rows.count == 1 {
                    ForEach(table.columns.indices,id:\.self) { i in
                        LabeledContent { Text(verbatim:table.rows[0][i]).accessibilityLabel(Text(verbatim:table.spokenValue(0,i))) } label: { Text(verbatim:table.columns[i]) }
                    }
                } else {
                    if !table.series.isEmpty {
                        Menu {
                            Button("Tabel") { selected = nil }
                            ForEach(table.series.keys.sorted(),id:\.self) { i in
                                Button { selected = i; selectedBar = nil } label: { Text(verbatim:table.columns[i]) }
                            }
                        } label: { Label("Vis som graf eller tabel",systemImage:"chart.bar") }
                    }
                    if let selected, let series = table.series[selected] {
                        Text(verbatim:table.columns[selected]).font(.headline)
                        Chart(series) { sample in
                            BarMark(x:.value("Tal",sample.number),y:.value("Post",sample.label))
                                .foregroundStyle(Color.indigo)
                                .opacity(selectedBar == nil || selectedBar == sample.label ? 1 : 0.4)
                        }.frame(height:CGFloat(max(160,series.count*32)))
                            .chartYSelection(value:$selectedBar)
                        if let point = series.first(where:{ $0.label == selectedBar }) {
                            Text(verbatim:point.label+" · "+table.rows[point.id][selected])
                        }
                    } else {
                        ScrollView(.horizontal) {
                            Grid(alignment:.leading,horizontalSpacing:14,verticalSpacing:9) {
                                GridRow {
                                    ForEach(table.columns,id:\.self) { Text(verbatim:$0).bold().frame(maxWidth:195,alignment:.leading) }
                                }
                                ForEach(table.rows.indices,id:\.self) { i in
                                    GridRow {
                                        ForEach(table.columns.indices,id:\.self) { j in
                                            Text(verbatim:table.rows[i][j]).frame(maxWidth:195,alignment:.leading)
                                                .accessibilityLabel(Text(verbatim:table.columns[j]))
                                                .accessibilityValue(Text(verbatim:table.spokenValue(i,j)))
                                        }
                                    }
                                }
                            }.textSelection(.enabled)
                        }
                    }
                }
                if table.hasMore { Text("Udvalgte felter og op til 40 poster.").font(.caption) }
                DisclosureGroup("Se kildesvaret") { Text(verbatim:output).font(.caption).textSelection(.enabled) }
            }.padding(12).labGlass(in:RoundedRectangle(cornerRadius:15))
        } else {
            Text(verbatim:output).font(.caption).textSelection(.enabled)
        }
    }
}
#endif
