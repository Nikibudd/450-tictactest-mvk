# TicTacTest

Tic-Tac-Toe als Konsolen-Applikation (Modul 450), im Modul 324 als Web-App in die Cloud gebracht.

**Spielen (prod): <http://zflwegn0wjpioy8sweeeqw6sm-abxrndxj0cgx.s3-website-us-east-1.amazonaws.com>**

Testumgebung (staging, für die Abnahme): <http://pztlwtybmnwz4rv4ngmpfuvni-qzgkvzswhdg2.s3-website-us-east-1.amazonaws.com>

Das Jar aus dem GitHub-Release läuft unverändert in einer Web-Konsole (ttyd) auf einer EC2-Instanz,
das Frontend ist eine statische Seite in einem S3-Bucket.

## Dokumentation

- [IAC.md](docs/IAC.md): Einstieg OpenTofu, State und Git, Kosten
- [webkonsole.md](docs/webkonsole.md): Web-Konsole, Sicherheit, Versionsabfrage, Frontend
- [deployment.md](docs/deployment.md): Infrastruktur, Deployment, Secrets, Reflexion
- [RELEASE.md](docs/RELEASE.md): Release-Prozess
- [environments.md](docs/environments.md): Umgebungskonzept dev, staging, prod und Umsetzung mit OpenTofu
- [TEST_CONCEPT.md](docs/TEST_CONCEPT.md), [TESTS.md](docs/TESTS.md), [COVERAGE.md](docs/COVERAGE.md): Tests (Modul 450)

## Struktur

| Ordner | Inhalt |
|--------|--------|
| `src/` | Spiel (Java) |
| `frontend/` | statische Webseite |
| `infra/` | OpenTofu: Modul (EC2, Elastic IP, S3-Buckets) und je ein Root-Modul für staging und prod |
| `deploy/` | systemd-Unit und nginx-Konfiguration für die Instanz |
| `scripts/` | lokaler Start, Deployment, Änderungserkennung |
