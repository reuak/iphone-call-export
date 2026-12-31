import SwiftUI
import AppKit

struct BackupItem: Identifiable, Hashable {
    var id: URL { path }
    let path: URL
    let deviceName: String
    let iosVersion: String
    let encrypted: Bool?
    let modified: Date
    let deviceIdentifier: String

    var title: String { deviceName.isEmpty ? path.lastPathComponent : deviceName }

    var subtitle: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let encryption = encrypted == true ? "verschlüsselt" : (encrypted == false ? "nicht verschlüsselt" : "Verschlüsselung unbekannt")
        return "iOS \(iosVersion.isEmpty ? "unbekannt" : iosVersion) · \(encryption) · Ordnerstand: \(formatter.string(from: modified))"
    }
}

struct StoredCall: Identifiable, Codable, Hashable {
    var id: String
    var deviceIdentifier: String
    var deviceName: String
    var date: String
    var time: String
    var timezone: String
    var durationSeconds: String
    var durationMinutes: String
    var direction: String
    var answered: String
    var phone: String
    var name: String
    var callListName: String
    var organization: String
    var contactSource: String
    var callType: String
    var country: String
    var provider: String
    var customer: String = ""
    var project: String = ""
    var note: String = ""
    var importedAt: Date = Date()
}

struct ImportState: Codable {
    var deviceIdentifier: String
    var deviceName: String
    var backupPath: String
    var backupModified: Date
    var importedAt: Date
}

struct PersistentStore: Codable {
    var calls: [StoredCall] = []
    var imports: [ImportState] = []
}

@MainActor
final class AppModel: ObservableObject {
    @Published var backups: [BackupItem] = []
    @Published var selectedBackup: BackupItem?
    @Published var password = ""
    @Published var matchContacts = true
    @Published var isRunning = false
    @Published var status = "Bereit"
    @Published var log = ""
    @Published var showError = false
    @Published var errorMessage = ""
    @Published var showDifferentDeviceWarning = false
    @Published var pendingDifferentDevice: BackupItem?
    @Published var lastImportResult: String?

    @Published var calls: [StoredCall] = []
    @Published var selectedCallID: String?
    @Published var searchText = ""
    @Published var dateFilter = ""
    @Published var nameFilter = ""
    @Published var phoneFilter = ""
    @Published var customerFilter = ""
    @Published var projectFilter = ""
    @Published var directionFilter = "Alle"
    @Published var exportFormat: ExportFormat = .csv

    private var process: Process?
    private var backupSearchRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MobileSync/Backup", isDirectory: true)
    private var store = PersistentStore()

    init() {
        loadStore()
        refreshBackups()
    }

    var filteredCalls: [StoredCall] {
        let parser = CallTimestampParser()
        return calls.filter { call in
            contains(call.date, dateFilter) &&
            contains(call.name, nameFilter) &&
            contains(call.phone, phoneFilter) &&
            contains(call.customer, customerFilter) &&
            contains(call.project, projectFilter) &&
            (directionFilter == "Alle" || call.direction == directionFilter) &&
            (searchText.isEmpty || [call.date, call.time, call.name, call.phone, call.customer, call.project, call.note, call.organization]
                .joined(separator: " ").localizedCaseInsensitiveContains(searchText))
        }
        .map { (call: $0, timestamp: parser.parse(date: $0.date, time: $0.time) ?? .distantPast) }
        .sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp > rhs.timestamp }
            return lhs.call.id < rhs.call.id
        }
        .map { $0.call }
    }

    var selectedCall: StoredCall? {
        guard let selectedCallID else { return nil }
        return calls.first(where: { $0.id == selectedCallID })
    }

    var requiresBackupPassword: Bool { selectedBackup?.encrypted != false }

    var canImportBackup: Bool {
        !isRunning && selectedBackup != nil && (!requiresBackupPassword || !password.isEmpty)
    }

    func selectBackup(_ backup: BackupItem?) {
        guard !isRunning else { return }
        if selectedBackup?.path != backup?.path || backup?.encrypted == false { password = "" }
        selectedBackup = backup
        lastImportResult = nil
    }

    func refreshBackups() {
        guard !isRunning else { return }
        backups = scanBackups(in: backupSearchRoot)
        let refreshed = backups.first(where: { $0.path == selectedBackup?.path && $0.deviceIdentifier == selectedBackup?.deviceIdentifier })
        selectBackup(refreshed ?? backups.first)

        if let newest = backups.first {
            let previous = store.imports
                .filter { $0.deviceIdentifier == newest.deviceIdentifier }
                .max(by: { $0.backupModified < $1.backupModified })
            if previous == nil {
                status = calls.isEmpty ? "Lokales Backup gefunden – bereit zum Einlesen" : "Backup eines noch nicht importierten Geräts gefunden"
            } else if newest.modified > (previous?.backupModified ?? .distantPast) {
                status = "Neueres Backup gefunden – neue Anrufe können ergänzt werden"
            } else {
                status = "\(calls.count) gespeicherte Telefonate · Backup ist aktuell"
            }
        } else {
            status = calls.isEmpty ? "Keine lokalen Finder-Backups gefunden" : "\(calls.count) gespeicherte Telefonate geladen"
        }
    }

    func useDefaultBackupFolder() {
        guard !isRunning else { return }
        backupSearchRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MobileSync/Backup", isDirectory: true)
        refreshBackups()
    }

    func chooseBackupFolder() {
        guard !isRunning else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Backup auswählen"
        panel.message = "Wähle den MobileSync/Backup-Ordner oder einen konkreten Geräte-Backup-Ordner."
        if panel.runModal() == .OK, let url = panel.url {
            let found = scanBackups(in: url)
            if found.isEmpty, let item = readBackup(at: url) {
                backupSearchRoot = url
                backups = [item]
                selectBackup(item)
            } else if !found.isEmpty {
                backupSearchRoot = url
                backups = found
                selectBackup(found.first)
            } else {
                presentError("Im ausgewählten Ordner wurde kein gültiges iPhone-Backup mit Manifest.plist gefunden.")
            }
        }
    }

    func importSelectedBackup(forceDifferentDevice: Bool = false) {
        guard !isRunning else { return }
        lastImportResult = nil
        password = selectedBackup?.encrypted == false ? "" : password
        guard let backup = selectedBackup else { presentError("Bitte zuerst ein Backup auswählen."); return }
        if backup.encrypted != false && password.isEmpty { presentError("Bitte das Backup-Passwort eingeben."); return }

        let knownDevices = Set(store.imports.map(\.deviceIdentifier).filter { !$0.isEmpty })
        if !forceDifferentDevice && !knownDevices.isEmpty && !knownDevices.contains(backup.deviceIdentifier) {
            pendingDifferentDevice = backup
            showDifferentDeviceWarning = true
            return
        }
        startImport(backup)
    }

    func confirmDifferentDeviceImport() {
        showDifferentDeviceWarning = false
        importSelectedBackup(forceDifferentDevice: true)
    }

    func updateSelectedAssignment(customer: String? = nil, project: String? = nil, note: String? = nil) {
        guard let id = selectedCallID, let index = calls.firstIndex(where: { $0.id == id }) else { return }
        if let customer { calls[index].customer = customer }
        if let project { calls[index].project = project }
        if let note { calls[index].note = note }
        store.calls = calls
        saveStore()
    }

    func exportFiltered(format: ExportFormat) {
        let rows = filteredCalls
        guard !rows.isEmpty else { presentError("Die gefilterte Ansicht enthält keine Telefonate."); return }
        let panel = NSSavePanel()
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.nameFieldStringValue = "telefonate-gefiltert.\(format.fileExtension)"
        panel.prompt = "Exportieren"
        if panel.runModal() != .OK || panel.url == nil { return }
        var url = panel.url!
        if url.pathExtension.lowercased() != format.fileExtension { url.appendPathExtension(format.fileExtension) }
        do {
            switch format {
            case .csv: try writeCSV(rows, to: url)
            case .excel: try writeSpreadsheetML(rows, to: url)
            case .pdf: try writePDF(rows, to: url)
            }
            status = "\(rows.count) gefilterte Telefonate exportiert"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            presentError("Export fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    private func startImport(_ backup: BackupItem) {
        guard let cli = Bundle.main.url(forResource: "iphone-call-export", withExtension: nil) else {
            presentError("Die eingebettete Export-Komponente fehlt. Bitte die App neu installieren.")
            return
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("iphone-call-export-\(UUID().uuidString).csv")
        isRunning = true
        status = backup.encrypted == false ? "Unverschlüsseltes Backup wird eingelesen …" : "Backup wird entschlüsselt und eingelesen …"
        log = ""

        let task = Process()
        task.executableURL = cli
        var args = ["--unlock", "--password-stdin", "--backup-root", backup.path.path, "--csv", tempURL.path]
        if matchContacts { args.append("--find-contacts") }
        task.arguments = args

        let input = Pipe()
        let output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = output

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.log.append(text) }
        }

        task.terminationHandler = { [weak self] process in
            Task { @MainActor in
                output.fileHandleForReading.readabilityHandler = nil
                self?.isRunning = false
                self?.password = ""
                defer { try? FileManager.default.removeItem(at: tempURL); self?.process = nil }
                guard process.terminationStatus == 0 else {
                    self?.status = "Import fehlgeschlagen"
                    self?.presentError(backup.encrypted == false
                        ? "Das Backup konnte nicht eingelesen werden. Prüfe den Zugriff auf den Backup-Ordner und ob das Backup vollständig ist. Weitere Details stehen im Protokoll."
                        : "Das Backup konnte nicht eingelesen werden. Prüfe das Backup-Passwort (nicht den iPhone-Code) und versuche es erneut. Weitere Details stehen im Protokoll.")
                    return
                }
                do {
                    let imported = try self?.readExportCSV(tempURL, backup: backup) ?? []
                    let added = self?.merge(imported) ?? 0
                    self?.store.imports.append(ImportState(
                        deviceIdentifier: backup.deviceIdentifier,
                        deviceName: backup.deviceName,
                        backupPath: backup.path.path,
                        backupModified: backup.modified,
                        importedAt: Date()
                    ))
                    self?.saveStore()
                    self?.status = added == 0 ? "Keine neuen Telefonate gefunden" : "\(added) neue Telefonate ergänzt"
                    self?.lastImportResult = self?.status
                } catch {
                    self?.status = "Import fehlgeschlagen"
                    self?.presentError("Die exportierten Daten konnten nicht übernommen werden: \(error.localizedDescription)")
                }
            }
        }

        do {
            try task.run()
            process = task
            input.fileHandleForWriting.write(Data((password + "\n").utf8))
            try? input.fileHandleForWriting.close()
        } catch {
            isRunning = false
            status = "Import fehlgeschlagen"
            password = ""
            presentError("Die Export-Komponente konnte nicht gestartet werden: \(error.localizedDescription)")
        }
    }

    private func merge(_ imported: [StoredCall]) -> Int {
        var existing = Dictionary(uniqueKeysWithValues: calls.map { ($0.id, $0) })
        var added = 0
        for call in imported {
            if let old = existing[call.id] {
                var merged = call
                merged.customer = old.customer
                merged.project = old.project
                merged.note = old.note
                existing[call.id] = merged
            } else {
                existing[call.id] = call
                added += 1
            }
        }
        calls = Array(existing.values)
        store.calls = calls
        return added
    }

    private func readExportCSV(_ url: URL, backup: BackupItem) throws -> [StoredCall] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let records = parseDelimited(text, delimiter: ";")
        guard let header = records.first else { return [] }
        let index = Dictionary(uniqueKeysWithValues: header.enumerated().map { ($0.element, $0.offset) })
        func value(_ row: [String], _ name: String) -> String {
            guard let i = index[name], i < row.count else { return "" }
            return row[i]
        }
        return records.dropFirst().filter { !$0.isEmpty }.map { row in
            let unique = value(row, "Eindeutige_ID")
            let fallback = [backup.deviceIdentifier, value(row, "Datum"), value(row, "Zeit"), value(row, "Rufnummer")].joined(separator: "|")
            return StoredCall(
                id: unique.isEmpty ? fallback : backup.deviceIdentifier + "|" + unique,
                deviceIdentifier: backup.deviceIdentifier,
                deviceName: backup.deviceName,
                date: value(row, "Datum"), time: value(row, "Zeit"), timezone: value(row, "Zeitzone"),
                durationSeconds: value(row, "Dauer_Sekunden"), durationMinutes: value(row, "Dauer_Minuten"),
                direction: value(row, "Richtung"), answered: value(row, "Angenommen"), phone: value(row, "Rufnummer"),
                name: value(row, "Name"), callListName: value(row, "Name_Anrufliste"),
                organization: value(row, "Kontakt_Organisation"), contactSource: value(row, "Kontaktquelle"),
                callType: value(row, "Anruftyp"), country: value(row, "Land"), provider: value(row, "Dienstanbieter")
            )
        }
    }

    private func parseDelimited(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.makeIterator()
        while let char = iterator.next() {
            if quoted {
                if char == "\"" {
                    quoted = false
                } else { field.append(char) }
            } else if char == "\"" {
                quoted = true
            } else if char == delimiter {
                row.append(field); field = ""
            } else if char == "\n" {
                row.append(field); rows.append(row); row = []; field = ""
            } else if char != "\r" {
                field.append(char)
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    private func writeCSV(_ rows: [StoredCall], to url: URL) throws {
        let headers = exportHeaders
        var lines = [headers.map(csvEscape).joined(separator: ";")]
        lines += rows.map { exportValues($0).map(csvEscape).joined(separator: ";") }
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func writeSpreadsheetML(_ rows: [StoredCall], to url: URL) throws {
        func cell(_ value: String) -> String { "<Cell><Data ss:Type=\"String\">\(xmlEscape(value))</Data></Cell>" }
        let header = exportHeaders.map(cell).joined()
        let body = rows.map { "<Row>\(exportValues($0).map(cell).joined())</Row>" }.joined()
        let xml = """
        <?xml version="1.0"?>
        <?mso-application progid="Excel.Sheet"?>
        <Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">
          <Worksheet ss:Name="Telefonate"><Table><Row>\(header)</Row>\(body)</Table></Worksheet>
        </Workbook>
        """
        try xml.write(to: url, atomically: true, encoding: .utf8)
    }

    private func writePDF(_ rows: [StoredCall], to url: URL) throws {
        let title = "Telefonate – gefilterte Ansicht\n\n"
        let header = "Datum\tZeit\tMin.\tName\tRufnummer\tKunde\tProjekt\n"
        let body = rows.map { "\($0.date)\t\($0.time)\t\($0.durationMinutes)\t\($0.name)\t\($0.phone)\t\($0.customer)\t\($0.project)" }.joined(separator: "\n")
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 1100, height: max(800, CGFloat(rows.count * 18 + 100))))
        textView.string = title + header + body
        textView.font = NSFont.monospacedSystemFont(ofSize: 9, weight: .regular)
        let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
        printInfo.orientation = .landscape
        let operation = NSPrintOperation.pdfOperation(with: textView, inside: textView.bounds, to: url, printInfo: printInfo)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run() else { throw NSError(domain: "PDF", code: 1, userInfo: [NSLocalizedDescriptionKey: "PDF konnte nicht erzeugt werden"]) }
    }

    private var exportHeaders: [String] {
        ["Datum", "Zeit", "Zeitzone", "Dauer_Sekunden", "Dauer_Minuten", "Richtung", "Angenommen", "Rufnummer", "Name", "Organisation", "Kunde", "Projekt", "Notiz", "Gerät"]
    }

    private func exportValues(_ c: StoredCall) -> [String] {
        [c.date, c.time, c.timezone, c.durationSeconds, c.durationMinutes, c.direction, c.answered, c.phone, c.name, c.organization, c.customer, c.project, c.note, c.deviceName]
    }

    private func csvEscape(_ value: String) -> String {
        if value.contains(";") || value.contains("\"") || value.contains("\n") { return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return value
    }

    private func xmlEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func contains(_ value: String, _ filter: String) -> Bool { filter.isEmpty || value.localizedCaseInsensitiveContains(filter) }

    private var storeURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("iPhone Call Export", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("telefonate.json")
    }

    private func loadStore() {
        guard let data = try? Data(contentsOf: storeURL), let decoded = try? JSONDecoder().decode(PersistentStore.self, from: data) else { return }
        store = decoded
        calls = decoded.calls
    }

    private func saveStore() {
        store.calls = calls
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func scanBackups(in root: URL) -> [BackupItem] {
        if let direct = readBackup(at: root) { return [direct] }
        guard let children = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        return children.compactMap(readBackup(at:)).sorted { $0.modified > $1.modified }
    }

    private func readBackup(at url: URL) -> BackupItem? {
        let manifestURL = url.appendingPathComponent("Manifest.plist")
        let infoURL = url.appendingPathComponent("Info.plist")
        guard FileManager.default.fileExists(atPath: manifestURL.path), let infoData = try? Data(contentsOf: infoURL), let info = try? PropertyListSerialization.propertyList(from: infoData, options: [], format: nil) as? [String: Any] else { return nil }
        var encrypted: Bool?
        if let manifestData = try? Data(contentsOf: manifestURL), let manifest = try? PropertyListSerialization.propertyList(from: manifestData, options: [], format: nil) as? [String: Any] { encrypted = manifest["IsEncrypted"] as? Bool }
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        let identifier = (info["Unique Identifier"] as? String) ?? (info["Target Identifier"] as? String) ?? url.lastPathComponent
        return BackupItem(path: url, deviceName: info["Device Name"] as? String ?? "", iosVersion: info["Product Version"] as? String ?? "", encrypted: encrypted, modified: values?.contentModificationDate ?? .distantPast, deviceIdentifier: identifier)
    }

    private func presentError(_ message: String) { errorMessage = message; showError = true }
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case csv = "CSV"
    case excel = "Excel"
    case pdf = "PDF"
    var id: String { rawValue }
    var fileExtension: String { self == .excel ? "xls" : rawValue.lowercased() }
}

@MainActor
final class BackupPresentation: ObservableObject {
    @Published var showBackup = false
}

struct BackupImportView: View {
    @ObservedObject var model: AppModel
    let firstStart: Bool
    let onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(firstStart ? "Willkommen bei iPhone Call Export" : "Backup einlesen")
                    .font(.largeTitle.bold())
                Text("Übernimm deine Telefonate aus einem lokalen iPhone-Backup. Die Daten bleiben auf diesem Mac.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if model.backups.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Noch kein Backup gefunden", systemImage: "externaldrive.badge.questionmark")
                                .font(.headline)
                            Text("Erstelle zuerst ein lokales Backup im Finder. Wenn du bereits eines hast, wähle den Ordner aus oder suche erneut. macOS kann für den Zugriff eine Berechtigung anfordern.")
                                .foregroundStyle(.secondary)
                            finderInstructions
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("1. Backup auswählen", systemImage: "externaldrive")
                                .font(.headline)
                            Picker("iPhone", selection: Binding(get: { model.selectedBackup }, set: { model.selectBackup($0) })) {
                                ForEach(model.backups) { backup in
                                    Text("\(backup.title) · \(backup.subtitle)").tag(Optional(backup))
                                }
                            }
                            .disabled(model.isRunning)
                            if let backup = model.selectedBackup {
                                Text(backup.subtitle).font(.callout).foregroundStyle(.secondary)
                            }
                            DisclosureGroup("Neues Backup erstellen") { finderInstructions.padding(.top, 8) }
                        }
                    }

                    HStack {
                        Button { model.refreshBackups() } label: { Label("Erneut suchen", systemImage: "arrow.clockwise") }
                        Button("Backup-Ordner auswählen …") { model.chooseBackupFolder() }
                        Button("Standardordner") { model.useDefaultBackupFolder() }
                    }
                    .disabled(model.isRunning)

                    if model.selectedBackup != nil {
                        Divider()
                        VStack(alignment: .leading, spacing: 10) {
                            Label("2. Telefonate einlesen", systemImage: "phone.arrow.down.left")
                                .font(.headline)
                            if model.requiresBackupPassword {
                                SecureField("Passwort des Finder-Backups", text: $model.password)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: 340)
                                    .disabled(model.isRunning)
                                Text("Das ist das Passwort des lokalen Backups, nicht der iPhone-Entsperrcode oder das Apple-Account-Passwort.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            } else {
                                Label("Für dieses Backup ist kein Passwort erforderlich.", systemImage: "checkmark.circle")
                                    .foregroundStyle(.secondary)
                            }
                            Toggle("Kontaktnamen zuordnen", isOn: $model.matchContacts)
                                .toggleStyle(.checkbox)
                                .disabled(model.isRunning)
                            HStack {
                                Button("Telefonate einlesen") { model.importSelectedBackup() }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.large)
                                    .disabled(!model.canImportBackup)
                                if model.isRunning {
                                    ProgressView().controlSize(.small)
                                    Text(model.status).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    if let result = model.lastImportResult {
                        Label(result + " · \(model.calls.count) Telefonate in der Anrufliste", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    if !model.log.isEmpty {
                        DisclosureGroup("Importprotokoll") {
                            ScrollView { Text(model.log).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                                .frame(height: 110)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                if !model.calls.isEmpty {
                    Text("\(model.calls.count) Telefonate in der Anrufliste").foregroundStyle(.secondary)
                }
                Spacer()
                if firstStart {
                    Button(model.calls.isEmpty && model.lastImportResult == nil ? "Ohne Import fortfahren" : "Anrufliste öffnen", action: onContinue)
                        .disabled(model.isRunning)
                        .controlSize(.large)
                } else {
                    Button("Schließen", action: onContinue)
                        .keyboardShortcut(.cancelAction)
                        .disabled(model.isRunning)
                        .controlSize(.large)
                }
            }
        }
        .padding(28)
        .frame(minWidth: 720, idealWidth: 780, minHeight: 540, idealHeight: 620)
        .interactiveDismissDisabled(model.isRunning)
        .alert("Backup einlesen", isPresented: $model.showError) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage) }
        .alert("Anderes iPhone erkannt", isPresented: $model.showDifferentDeviceWarning) {
            Button("Abbrechen", role: .cancel) {}
            Button("Als weiteres Gerät importieren") { model.confirmDifferentDeviceImport() }
        } message: {
            Text("Das ausgewählte Backup gehört nicht zu einem bisher importierten Gerät. Die Anrufe werden separat gespeichert.")
        }
    }

    private var finderInstructions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("1. Verbinde dein iPhone mit dem Mac und bestätige bei Bedarf „Diesem Computer vertrauen“.")
            Text("2. Wähle dein iPhone in der Finder-Seitenleiste unter „Orte“. Wähle unter „Allgemein“ die Sicherung aller Daten auf diesem Mac. Aktiviere „Lokales Backup verschlüsseln“ und merke dir das Passwort.")
            Text("3. Klicke im Finder auf „Backup jetzt erstellen“. Wenn das Backup fertig ist, kehre hierher zurück und klicke auf „Erneut suchen“.")
            Button { _ = NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser) } label: {
                Label("Finder öffnen", systemImage: "folder")
            }
            .help("Öffnet ein Finder-Fenster. Wähle darin dein angeschlossenes iPhone.")
            Text("Das Backup wird im Finder erstellt, nicht durch diese App.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .disabled(model.isRunning)
    }
}

struct ContentView: View {
    @ObservedObject var model: AppModel
    let importPresented: Bool
    let onImport: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            filterBar
            Divider()
            HSplitView {
                callTable
                detailEditor
                    .frame(minWidth: 260, idealWidth: 300, maxWidth: 360)
            }
            Divider()
            footer
        }
        .frame(minWidth: 1150, minHeight: 700)
        .alert("iPhone Call Export", isPresented: Binding(get: { !importPresented && model.showError }, set: { model.showError = $0 })) { Button("OK", role: .cancel) {} } message: { Text(model.errorMessage) }
        .alert("Anderes iPhone erkannt", isPresented: Binding(get: { !importPresented && model.showDifferentDeviceWarning }, set: { model.showDifferentDeviceWarning = $0 })) {
            Button("Abbrechen", role: .cancel) {}
            Button("Als weiteres Gerät importieren") { model.confirmDifferentDeviceImport() }
        } message: {
            Text("Das ausgewählte Backup gehört nicht zu einem bisher importierten Gerät. Die Anrufe werden getrennt über die Geräte-ID gespeichert und nicht mit einem anderen iPhone verwechselt.")
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Telefonate").font(.title.bold())
                Text("Dauerhafte Anrufliste mit Kunden- und Projektzuordnung").foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(model.filteredCalls.count) von \(model.calls.count)").monospacedDigit()
            Button(action: onImport) { Label("Backup einlesen …", systemImage: "square.and.arrow.down") }
                .disabled(model.isRunning)
                .buttonStyle(.borderedProminent)
        }.padding(16)
    }

    private var filterBar: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Alles durchsuchen", text: $model.searchText)
                TextField("Datum", text: $model.dateFilter).frame(width: 110)
                TextField("Name", text: $model.nameFilter).frame(width: 150)
                TextField("Rufnummer", text: $model.phoneFilter).frame(width: 140)
                TextField("Kunde", text: $model.customerFilter).frame(width: 140)
                TextField("Projekt", text: $model.projectFilter).frame(width: 140)
                Picker("Richtung", selection: $model.directionFilter) {
                    Text("Alle").tag("Alle"); Text("eingehend").tag("eingehend"); Text("ausgehend").tag("ausgehend")
                }.frame(width: 130)
            }
            HStack {
                Spacer()
                Picker("Format", selection: $model.exportFormat) { ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 120)
                Button("Gefilterte Ansicht exportieren …") { model.exportFiltered(format: model.exportFormat) }
            }
        }.padding(10)
    }

    private var callTable: some View {
        Table(model.filteredCalls, selection: $model.selectedCallID) {
            TableColumn("Datum", value: \.date).width(min: 90, ideal: 100)
            TableColumn("Zeit", value: \.time).width(min: 70, ideal: 80)
            TableColumn("Min.", value: \.durationMinutes).width(min: 55, ideal: 65)
            TableColumn("Richtung", value: \.direction).width(min: 80, ideal: 90)
            TableColumn("Name", value: \.name).width(min: 140, ideal: 190)
            TableColumn("Rufnummer", value: \.phone).width(min: 120, ideal: 145)
            TableColumn("Kunde", value: \.customer).width(min: 110, ideal: 150)
            TableColumn("Projekt", value: \.project).width(min: 110, ideal: 150)
            TableColumn("Gerät", value: \.deviceName).width(min: 90, ideal: 120)
        }
    }

    private var detailEditor: some View {
        Group {
            if let call = model.selectedCall {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Zuordnung").font(.headline)
                    Text(call.name.isEmpty ? call.phone : call.name).font(.title3.bold())
                    Text("\(call.date) · \(call.time) · \(call.durationMinutes) Min.").foregroundStyle(.secondary)
                    Divider()
                    Text("Kunde").font(.caption).foregroundStyle(.secondary)
                    TextField("Kunde", text: Binding(get: { model.selectedCall?.customer ?? "" }, set: { model.updateSelectedAssignment(customer: $0) }))
                    Text("Projekt").font(.caption).foregroundStyle(.secondary)
                    TextField("Projekt", text: Binding(get: { model.selectedCall?.project ?? "" }, set: { model.updateSelectedAssignment(project: $0) }))
                    Text("Notiz").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: Binding(get: { model.selectedCall?.note ?? "" }, set: { model.updateSelectedAssignment(note: $0) })).frame(minHeight: 100)
                    Divider()
                    Text(call.phone).textSelection(.enabled)
                    Text(call.organization).foregroundStyle(.secondary)
                    Spacer()
                }.padding(14)
            } else {
                if #available(macOS 14.0, *) {
                    ContentUnavailableView("Kein Telefonat ausgewählt", systemImage: "phone", description: Text("Wähle eine Zeile aus, um Kunde und Projekt zuzuordnen."))
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "phone").font(.largeTitle)
                        Text("Kein Telefonat ausgewählt").font(.headline)
                        Text("Wähle eine Zeile aus, um Kunde und Projekt zuzuordnen.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Text(model.status).foregroundStyle(.secondary)
            Spacer()
            DisclosureGroup("Protokoll") {
                ScrollView { Text(model.log.isEmpty ? "Noch keine Ausgabe." : model.log).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: 520, alignment: .leading) }
                    .frame(width: 520, height: 120)
            }.frame(width: 620)
        }.padding(10)
    }
}

@main
struct IPhoneCallExportApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var presentation = BackupPresentation()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model, importPresented: presentation.showBackup, onImport: { presentation.showBackup = true })
                .sheet(isPresented: $presentation.showBackup, onDismiss: { model.password = "" }) {
                    BackupImportView(model: model, firstStart: false, onContinue: { presentation.showBackup = false })
                }
        }
        .windowStyle(.titleBar)
    }
}
