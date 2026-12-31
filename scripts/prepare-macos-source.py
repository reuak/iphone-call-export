#!/usr/bin/env python3
"""Prepare the installer Swift source; shared with the non-installing build check."""
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
export_guard = 'let rows = filteredCalls\n        guard !rows.isEmpty else { presentError("Die gefilterte Ansicht enthält keine Telefonate."); return }'
if source.count(export_guard) != 1:
    raise SystemExit("Export-Schutz konnte nicht eindeutig eingebaut werden")
source = source.replace(
    'let rows = filteredCalls\n        guard !rows.isEmpty else { presentError("Die gefilterte Ansicht enthält keine Telefonate."); return }',
    'let rows = filteredCalls\n        guard !rows.isEmpty else { presentError("Die gefilterte Ansicht enthält keine Telefonate."); return }\n        if rows.count > 100 && !LicenseService.shared.isLicensed {\n            presentError("Die Testversion exportiert höchstens 100 Einträge. Bitte enger filtern oder einen gültigen Lizenzcode aktivieren.")\n            return\n        }'
)
legacy_main = '@main\nstruct IPhoneCallExportApp: App {'
if source.count(legacy_main) != 1:
    raise SystemExit("App-Einstieg konnte nicht eindeutig eingebaut werden")
source = source.replace(legacy_main, 'struct LegacyIPhoneCallExportApp: App {')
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
