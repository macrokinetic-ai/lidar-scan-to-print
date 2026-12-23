# Connectors - add your printer in an afternoon

One connector per printer family, one folder each, all behind the same
small protocol (`PrinterConnector.swift`):

```swift
name
find() -> [Printer]
check(printer) -> ready / why not
send(file, printer)      // NEVER starts a print
start(job)               // only after a human tap
status(job)
```

Start by copying `Example/ExampleConnector.swift` - it is a complete,
working connector that "prints" into a folder, commented line by line.
Test against `Testing/FakePrinter.swift` (no real machine needed), and run
`Testing/ConnectorTestKit.swift` - the test set every connector must pass:

- `find()` answers and does not hang
- `check()` gives a plain-language reason when not ready
- `send()` of a missing file throws
- `send()` NEVER starts a print by itself
- `status()` of an unknown job does not crash or claim progress

`swift run selftest` runs the kit over every connector in the repo.

Safety rules (BRIEF.md, tested where testable): a connector never slices;
start always follows a human confirmation showing printer, size, time and
"is the plate empty?"; access codes only in the Keychain; home network
only, nothing through anyone's server.

## The table

| Connector | Route | Who made it | Tested on a real printer | State |
|---|---|---|---|---|
| Bambu Studio (`Bambu/BambuStudioConnector.swift`) | 1 - open the checked 3MF in Bambu Studio; the person presses Print there | MacroKinetic | not yet (code ready; opening was not exercised while the A1 was busy printing) | works in tests; `start()` always refuses (by design) |
| Bambu Connect (`Bambu/BambuConnectConnector.swift`) | 2 - `bambu-connect://import-file` with a sliced .gcode.3mf | MacroKinetic | **NOT TESTED** - written from Bambu's wiki only | code only |
| Example (`Example/`) | - | MacroKinetic | n/a (it prints to a folder) | working reference |
| Fake printer (`Testing/`) | - | MacroKinetic | n/a | test double |

Route 3 (Direct to the printer: FTPS + MQTT in LAN-only Developer Mode) is
**not in this version at all** - it cuts the printer off from the Bambu
cloud and Bambu Handy and removes the printer's own sender check, so it
stays off until someone turns it on knowingly. Community connectors
(OctoPrint, Klipper/Moonraker, PrusaLink, ...) are welcome - copy the
Example, keep the rules, send a pull request with the test kit passing.

Open question for route 2 (from BRIEF.md): can Bambu Handy on the phone
open a sliced .gcode.3mf from the share sheet? Sources disagree
(speakcad.com says yes, forma3d.app says raw STL/3MF no). Needs a try on
the real iPhone; write down what actually happens.
