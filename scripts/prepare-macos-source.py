#!/usr/bin/env python3
"""Prepare the installer Swift source; shared with the non-installing build check."""
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
source = source.replace(
    'guard !password.isEmpty else { presentError("Bitte das Backup-Passwort eingeben."); return }',
    'if backup.encrypted != false && password.isEmpty { presentError("Bitte das Backup-Passwort eingeben."); return }'
)
source = source.replace(
    'status = "Backup wird entschlüsselt und eingelesen …"',
    'status = backup.encrypted == false ? "Unverschlüsseltes Backup wird eingelesen …" : "Backup wird entschlüsselt und eingelesen …"'
)
source = source.replace(
    'SecureField("Backup-Passwort", text: $model.password)',
    'SecureField(model.selectedBackup?.encrypted == false ? "Kein Passwort erforderlich" : "Backup-Passwort", text: $model.password)\n                        .disabled(model.selectedBackup?.encrypted == false)'
)
source = source.replace(
    'let rows = filteredCalls\n        guard !rows.isEmpty else { presentError("Die gefilterte Ansicht enthält keine Telefonate."); return }',
    'let rows = filteredCalls\n        guard !rows.isEmpty else { presentError("Die gefilterte Ansicht enthält keine Telefonate."); return }\n        if rows.count > 100 && !LicenseService.shared.isLicensed {\n            presentError("Die Testversion exportiert höchstens 100 Einträge. Bitte enger filtern oder einen gültigen Lizenzcode aktivieren.")\n            return\n        }'
)
source = source.replace('@main\nstruct IPhoneCallExportApp: App {', 'struct LegacyIPhoneCallExportApp: App {')
old_pdf = '''        let operation = NSPrintOperation.pdfOperation(with: textView, inside: textView.bounds, to: url, printInfo: printInfo)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run() else { throw NSError(domain: "PDF", code: 1, userInfo: [NSLocalizedDescriptionKey: "PDF konnte nicht erzeugt werden"]) }
'''
new_pdf = '''        let pdfData = NSMutableData()
        let operation = NSPrintOperation.pdfOperation(with: textView, inside: textView.bounds, to: pdfData, printInfo: printInfo)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run() else {
            throw NSError(domain: "PDF", code: 1, userInfo: [NSLocalizedDescriptionKey: "PDF konnte nicht erzeugt werden"])
        }
        guard pdfData.write(to: url, atomically: true) else {
            throw NSError(domain: "PDF", code: 2, userInfo: [NSLocalizedDescriptionKey: "PDF-Datei konnte nicht gespeichert werden"])
        }
'''
if old_pdf not in source:
    raise SystemExit("PDF-Code konnte im Swift-Quelltext nicht gefunden werden")
source = source.replace(old_pdf, new_pdf)
Path(sys.argv[2]).write_text(source)
