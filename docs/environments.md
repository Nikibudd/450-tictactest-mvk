# Umgebungskonzept

Auftrag 324-1 "Warum mehrere Umgebungen?". In diesem Auftrag wird nichts gebaut. Das Konzept ist die Grundlage für
324-2 (prod aufbauen, die bestehende Umgebung wird staging), 324-3 (Promotion und Hotfix) und 450-1 (Testkonzept und
Quality Gates).

Heute gibt es in AWS genau eine Umgebung (siehe [deployment.md](deployment.md)). Jeder Tag `v*` deployt direkt
dorthin. Ein fehlerhafter Release trifft sofort alle, die spielen.

| Was wir haben                                                                                  | Was es künftig ist                      |
| ---------------------------------------------------------------------------------------------- | ---------------------------------------- |
| Devcontainer (Build, Tests) und `scripts/run-local.sh` (Web-Konsole auf dem eigenen Rechner) | **dev**                            |
| Pipeline in GitHub Actions, Container aus dem Devcontainer-Image                               | **CI** (keine dauerhafte Umgebung) |
| EC2-Instanz, Elastic IP, zwei S3-Buckets, mit OpenTofu aufgebaut                               | **staging**                        |
| Tag `v*` → GitHub-Release → `deploy.yaml`                                                | der Weg von dev nach staging             |
| –                                                                                             | **prod** gibt es noch nicht        |

## Teil 1: Wozu mehrere Umgebungen?

### 1. Was gehört bei uns alles zur Umgebung?

| Bestandteil             | Bei unserer AWS-Umgebung                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Infrastruktur** | EC2 `t2.micro` (Amazon Linux 2023, fester AMI-Name) mit 8 GB EBS-Disk, Elastic IP, Security Group (80 für alle, 22 nur eigene IP), Key Pair, `LabInstanceProfile`. Öffentlicher S3-Bucket als Static Website (Frontend), privater S3-Bucket (Jars). Auf der Instanz: Corretto 25, nginx, ttyd 1.7.7, systemd-Dienst `tictactest`, alles von `user_data` eingerichtet. Dazu der OpenTofu-State, der weiss, welche realen Ressourcen zu dieser Umgebung gehören. |
| **Konfiguration** | `config.js` im Frontend-Bucket mit `backendUrl` (schreibt OpenTofu). Die Variablen in `infra/variables.tf` und `terraform.tfvars` (Region, Instanztyp, Paketversionen, `ssh_allowed_cidr`). Die Variablen im GitHub-Environment `production` (`INSTANCE_ID`, Buckets, URLs, Region). Die ttyd- und JVM-Optionen in `deploy/tictactest.service` (`--max-clients 8`, `-Xmx32m`, `LANG=C.UTF-8`) und `deploy/tictactest.nginx.conf`.                 |
| **Artefakt**      | Aus dem GitHub-Release: `tictactest-<version>.jar` und `tictactest-frontend-<version>.zip` (enthält `version.json`). Auf der Instanz liegt das Jar unter `/opt/tictactest/releases/<version>/` mit `version.txt`, der Symlink `current` zeigt auf die laufende Version. Die letzten drei Releases bleiben liegen.                                                                                                                                            |
| **Daten**         | Spielstände gibt es keine, jede Partie lebt nur so lange wie ihr Java-Prozess. Trotzdem entstehen Daten: nginx-Logs (mit IP-Adressen der Spielenden, also Personendaten), Journal des Dienstes (Ausgabe und Stacktraces), Verlauf der SSM-Befehle, CloudTrail, Kopien der Jars im Artefakt-Bucket, Deployment-Verlauf in GitHub.                                                                                                                                         |
| **Personen**      | Spielende: alle, die die URL kennen (Port 80 und Frontend-Bucket sind öffentlich). Wir als Team: `tofu` und SSM mit dem Profil `learnerlab`, SSH mit privatem Schlüssel von der eigenen IP. Die Pipeline: Secrets im Environment `production`, nur von `main` und Tags `v*`. Das Learner Lab selbst: stoppt und startet die Instanz mit eigener Identität (CloudTrail).                                                                                      |

### 2. Welche Probleme hätte eine zweite Umgebung verhindert, welche nicht?

**Verhindert** (bzw. gefunden, bevor Spielende etwas merken):

| Problem aus den Web-App-Aufträgen                                                                                        | Mit staging                                                                                                                                                                                                                                                                                  |
| ------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Kaputter Release `v1.5.0`: Jar mit falscher `Main-Class`, alle Tests grün                                            | Bei uns hat der Rauchtest vor dem Umschalten das Schlimmste verhindert. Ein Fehler, den der Rauchtest nicht sieht (z. B. Absturz erst nach dem ersten Zug), wäre ohne staging direkt bei den Spielenden gelandet. Mit staging fällt er bei der Abnahme auf, prod läuft unberührt weiter. |
| Rollback `v1.4.0` → `v1.3.0` liess das alte Frontend stehen (`aws s3 sync` und Zeitstempel)                        | Den Fehler hat die Prüfung im Workflow gefunden, aber auf der einzigen Umgebung. Änderungen an `scripts/` und Workflows sind kein Artefakt und werden nur durch Ausführen getestet. Auf staging probt man sie zuerst.                                                                   |
| Geänderte Einrichtung (`user_data`) ersetzt die Instanz, danach läuft **keine** Version (`/version.txt` 404)  | Auf staging sieht man das, bevor man es auf prod tut, und plant für prod: `apply`, Instanz-ID nach GitHub, sofort neu deployen.                                                                                                                                                           |
| `tofu destroy`/`apply` im neuen Lab: neue URLs, alle GitHub-Variablen und der README-Link müssen nachgeführt werden | Auf staging geübt, ist es für prod eine bekannte Checkliste statt einer Überraschung.                                                                                                                                                                                                     |

**Nicht verhindert**:

| Problem                                                                                                                                 | Warum nicht                                                                                                                                                                                    |
| --------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Abgelaufene Learner-Lab-Credentials, Instanz kam nach dem ersten Session-Neustart nicht zurück, altes Lab-Konto nicht mehr zugänglich | staging und prod lägen im selben Learner-Lab-Konto. Was das Konto oder die Plattform betrifft, trifft beide Umgebungen gleichzeitig. Mehr Isolation gäbe nur ein eigenes Konto pro Umgebung. |
| Einschränkungen des Learner Labs (Buckets nur über `awscc`, keine eigenen IAM-Rollen)                                               | Eigenschaft der Plattform, gilt für jede Umgebung. staging hätte sie nur früher gezeigt.                                                                                                    |
| Falsches `AWS_PROFILE` als GitHub-Secret hochgeladen                                                                                  | Fehler beim lokalen Einrichten. Mit zwei Environments gibt es doppelt so viele Secrets, also eher mehr Gelegenheit dafür.                                                                     |
| Laufende Partien brechen bei jedem Deployment ab (`systemctl restart`)                                                                | Passiert auch beim Deployment nach prod, egal wie gut staging geprüft hat. Dagegen hilft nur ein anderes Deployment-Verfahren (Blue-Green mit Draining).                                      |
| Web-Filter blockiert URLs mit reiner IP-Adresse                                                                                         | Nur gefunden, wenn auf staging aus demselben Netz getestet wird wie die Spielenden spielen.                                                                                                    |
| Fehler, die alle Tests und die Abnahme übersehen                                                                                       | staging ist nur so gut wie die Prüfungen, die dort laufen.                                                                                                                                    |

### 3. Warum genügt es nicht, lokal oder im Devcontainer zu prüfen?

dev ist **nicht** wie prod:

|                | dev                                                                  | AWS                                                                                           |
| -------------- | -------------------------------------------------------------------- | --------------------------------------------------------------------------------------------- |
| Betriebssystem | Devcontainer: Alpine (musl), Web-Konsole lokal auf macOS             | Amazon Linux 2023 (glibc)                                                                     |
| Java           | Zulu 25 (musl-Build), lokal irgendein Java 21+                       | Corretto 25, fixe Paketversion                                                                |
| Architektur    | meist `aarch64` (Mac)                                              | `x86_64`                                                                                    |
| ttyd, nginx    | nicht im Devcontainer, lokal per `brew` in nicht fixierter Version | fixe Versionen, ttyd mit Prüfsumme                                                           |
| Dienst         | ttyd im Vordergrund als eigener Benutzer                             | systemd, Benutzer `tictactest`, `ProtectSystem=strict`, `NoNewPrivileges`               |
| Speicher       | viele GB                                                             | 1 GB, darum `--max-clients 8`                                                               |
| Netzwerk       | `localhost`, kein Web-Filter, keine Security Group                 | öffentliche URL über Elastic-IP-Hostname, S3 Static Website, Firewall, Netze der Spielenden |
| Konfiguration  | `frontend/config.js` aus dem Repo                                  | `config.js` von OpenTofu                                                                    |
| Deployment     | gibt es nicht                                                        | S3, SSM, Symlink, Neustart, Versionsprüfung                                                  |
| Berechtigungen | keine                                                                | Policies des Learner Labs (z. B. `s3:GetBucketObjectLockConfiguration` verboten)            |

Lokal prüft man den Code, nicht das Zusammenspiel. Das Deployment selbst, die Konfiguration aus der Infrastruktur und
die Rechte in AWS laufen lokal nie. Ausserdem läuft lokal meist ein eigener Build, nicht das Release-Artefakt
(ausser mit `scripts/run-local.sh <tag>`).

### 4. Warum testet man nicht einfach direkt auf prod?

- **Spielende sind die Testenden.** Jeder Fehler trifft echte Nutzende. Ohne Rauchtest wäre die Seite bei `v1.5.0`
  kaputt gewesen, bis ein Rollback durch ist (gemessen 30 bis 110 Sekunden).
- **Manche Tests stören den Betrieb**: Ein Lasttest belegt alle 8 Plätze, ein absichtlich kaputter Release oder ein
  Rollback-Test unterbricht Partien, `tofu destroy`/`apply` ändert sogar die URL.
- **Testdaten mischen sich mit echten Daten**: Mit einer Rangliste stünden Testspiele zwischen echten Einträgen.
- **Abnahme kommt zu spät**: Die Entscheidung "darf dieser Release zu den Spielenden?" muss fallen, *bevor* er dort ist.
- **Experimente sind riskant**: Auf prod probiert man nichts aus, dessen Ergebnis man nicht kennt (z. B. Instanz ersetzen).

Gewisse Prüfungen gehören trotzdem auf prod: der Rauchtest und die Versionsprüfung nach jedem Deployment, später ein
Monitoring. Sie ergänzen staging, sie ersetzen es nicht.

### 5. Wer arbeitet wo, und wer merkt einen Fehler?

| Umgebung | Wer arbeitet dort?                                                                                     | Wer merkt einen Fehler?                                                                                                                                                                                                      |
| -------- | ------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| dev      | jede Person aus dem Team auf dem eigenen Rechner                                                       | die Person selbst, sofort                                                                                                                                                                                                    |
| CI       | niemand direkt, die Pipeline                                                                           | wer den Push oder PR gemacht hat (roter Check)                                                                                                                                                                               |
| staging  | Team, Abnahme (z. B. eine andere Gruppe oder die Lehrperson), Pipeline mit Rauch- und End-to-End-Tests | die Pipeline und wer abnimmt, **sonst niemand**. Auf staging bemerkt nur jemand einen Fehler, der aktiv prüft.                                                                                                        |
| prod     | Spielerinnen und Spieler, das Team nur für Betrieb                                                    | heute: die Versionsprüfung im Deploy-Workflow, danach **die Spielenden**. Sie melden sich, oder sie kommen einfach nicht wieder. Wir merken es nur, wenn uns jemand Bescheid gibt. Darum braucht prod ein Monitoring. |

### 6. Was wird komplizierter?

1. **Doppelte Infrastruktur**: Ein eigener OpenTofu-State pro Umgebung (mit einem gemeinsamen State würde `apply` für
   staging die prod-Instanz ersetzen), eindeutige Namen, doppelte Kosten (je rund 13 USD pro Monat für Instanz, Elastic
   IP und Disk im begrenzten Lab-Budget).
2. **Doppelte Konfiguration**: Zwei GitHub-Environments mit je eigenen Variablen und Secrets. Nach jedem Lab-Start
   Credentials an zwei Orte, nach jedem `apply` die richtigen Variablen in das richtige Environment. Jede Stelle ist
   eine Gelegenheit, staging und prod zu verwechseln.
3. **Mehrere Versionen gleichzeitig**: staging ist prod voraus. Man muss wissen, was wo läuft. Unsere
   Änderungserkennung vergleicht mit dem vorherigen Tag und geht davon aus, dass dieser überall läuft. Das stimmt nicht
   mehr.
4. **Längerer, komplexerer Weg**: Promotion, Freigaben, ein Hotfix-Weg, Releases, die abgelehnt werden. Ein Fix
   braucht länger bis zu den Spielenden.
5. **Gleichhalten (Drift)**: Jede Änderung an `infra/` oder `deploy/` muss in beide Umgebungen. Eine Handänderung auf
   staging macht staging weniger aussagekräftig.

### 7. Genügt manchmal eine einzige Umgebung?

Ja, wenn ein Fehler wenig kostet und schnell behoben ist:

- Prototypen, Lernprojekte und Proof of Concepts ohne echte Nutzende. Das war TicTacTest bis jetzt.
- Interne Werkzeuge, deren Nutzende zugleich die Entwickelnden sind.
- Wenn der Aufwand für eine zweite Umgebung grösser ist als der mögliche Schaden und ein Rollback zuverlässig und
  schnell ist (bei uns gemessen 30 bis 110 Sekunden).
- Kurzlebige Vorschau-Umgebungen pro Pull Request können eine dauerhafte staging-Umgebung teilweise ersetzen.

Sobald echte Nutzende oder echte Daten dazukommen, reicht eine Umgebung nicht mehr.

### Plenum

**Unsere drei wichtigsten Gründe:**

1. Spielende sehen nur Releases, die vorher auf einer prod-ähnlichen Umgebung geprüft und abgenommen wurden.
2. Deployment und Infrastrukturänderungen (Skripte, `user_data`, Rollback, Neuaufbau) lassen sich realistisch proben,
   ohne dass jemand etwas merkt.
3. Prüfungen dürfen Zeit brauchen und zerstörerisch sein (Lasttest, absichtlich kaputter Release).

**Komplizierter wird:** Es laufen mehrere Versionen gleichzeitig, und man muss jederzeit wissen, welche wo läuft.

**Ergänzungen aus dem Plenum:**

> Nach der Lektion ergänzen: Gründe der anderen Gruppen, die wir nicht hatten.

## Teil 2: Umgebungsmatrix

**U** = setzen wir in diesem Projekt um (heute schon oder in 324-2/324-3). **K** = gilt nur konzeptionell.

| Kriterium                                                  | dev                                                                                                                                                        | staging                                                                                                                                                                                                                                     | prod                                                                                                                                                                                                                                                                               |
| ---------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Zweck                                                      | entwickeln, ausprobieren                                                                                                                                   | Release prüfen und abnehmen, bevor er zu den Spielenden geht. Deployment- und Infrastrukturänderungen proben (Rollback, Neuaufbau). **U**                                                                                           | Spielen. Läuft stabil, bekommt nur abgenommene Releases. **U**                                                                                                                                                                                                              |
| Wer benutzt die Umgebung?                                  | jede Person aus dem Team für sich                                                                                                                         | Team, Pipeline (Rauch-, End-to-End-Tests), Abnahme durch eine andere Person **U**                                                                                                                                                     | Spielerinnen und Spieler; Team nur für den Betrieb **U**                                                                                                                                                                                                                    |
| Wo läuft sie?                                             | Devcontainer, lokal                                                                                                                                        | AWS (unsere bestehende Umgebung) **U**                                                                                                                                                                                                | AWS (neu), gleiches Learner-Lab-Konto **U**, eigenes Konto **K**                                                                                                                                                                                                       |
| Was wird deployt (lokaler Build oder Release-Artefakt)?    | lokaler Build (`./gradlew build`, `frontend/` direkt). Zum Nachstellen eines Fehlers ein Release-Artefakt (`scripts/run-local.sh <tag>`) **U** | Release-Artefakte aus dem GitHub-Release, unverändert **U**                                                                                                                                                                          | **dieselben** Release-Artefakte wie auf staging, nichts wird neu gebaut **U**                                                                                                                                                                                          |
| Was löst ein Deployment aus?                              | die Entwicklerin selbst; CI baut bei jedem Push **U**                                                                                                | ein Release (Tag `v*`) **U**                                                                                                                                                                                                        | manueller Knopf (Workflow "promote" mit Tag), nur für Releases, die auf staging laufen und abgenommen sind. Freigabe über Required Reviewers im Environment `production` **U**                                                                                           |
| Debug-Ausgaben, Fehlermeldungen, Log-Level                 | alles: Stacktraces, Debugger in der IDE, Testreports                                                                                                       | gleiches Artefakt wie prod, also gleiche Ausgaben. Team liest alle Logs (`journalctl`, nginx, SSM). Ein höheres Log-Level nur über Konfiguration (Umgebungsvariable in der systemd-Unit), nie über einen anderen Build **K**     | keine Stacktraces bei den Spielenden (heute zeigt eine ungültige Eingabe den Stacktrace im Terminal) **K**; Log-Level INFO/WARN, Logs nur für das Team **K**                                                                                                         |
| Daten: Welche gibt es, dürfen sie verloren gehen? Backup? | Testdaten, lokal, dürfen jederzeit verloren gehen, kein Backup, per Skript neu erzeugbar **K**                                                      | künstliche Testdaten oder anonymisierte Kopie von prod (keine echten Namen), dürfen verloren gehen, werden nach Neuaufbau neu befüllt. Datenmigrationen hier zuerst üben **K**                                                    | echte Spielstände und Rangliste, dürfen **nicht** verloren gehen. Ausserhalb der Instanz speichern (z. B. RDS oder DynamoDB statt EBS-Disk), tägliches Backup, Wiederherstellung getestet **K**. Heute nur Logs mit IP-Adressen: Aufbewahrung begrenzen **K** |
| Zugriff: Wer darf was (Applikation, Logs, SSH)?            | Entwickler alles                                                                                                                                           | Applikation: Team und Abnahme (im Lab öffentlich **U**, sonst nur bestimmte IPs oder Login **K**). Logs: Team. SSH: Team von der eigenen IP **U**. Deployen: Pipeline mit Secrets im Environment `staging` **U** | Applikation: alle. Logs: Team, nur lesen. SSH: Port 22 zu, im Notfall SSM **U**. Deployen: nur die Pipeline im Environment `production`, nach Freigabe durch eine zweite Person **U**                                                                                |
| Grösse der Infrastruktur                                  | ein Rechner, ein Prozess pro Partie                                                                                                                        | wie prod: `t2.micro`, eine Instanz. Sonst sagt ein Lasttest nichts über prod. **U**                                                                                                                                                | `t2.micro` reicht für 8 gleichzeitige Partien **U**. Bei mehr Spielenden grössere oder mehrere Instanzen hinter einem Load Balancer, staging dann gleich gross **K**                                                                                               |
| Darf die Umgebung jederzeit abgebaut werden?               | ja                                                                                                                                                         | ja, wenn keine Abnahme läuft. Neuaufbau in wenigen Minuten (gemessen: `tofu apply` 30 s, Einrichtung der Instanz rund 1 min, Deploy 26 s), danach neue URL und neue GitHub-Variablen **U**                                         | nein, nur geplant und angekündigt. Die URL würde sich ändern, Spielende verlieren den Link. Mit Daten nur nach Backup. **U**. Das Learner Lab stoppt trotzdem beide am Ende jeder Session (Plattform).                                                                    |
| Woran erkennt man, in welcher Umgebung man ist?            | URL `localhost:8080`/`:8000`, Terminal im Devcontainer                                                                                                 | Banner "STAGING" in anderer Farbe, Titel "TicTacTest (staging)", Umgebung und Version in der Fusszeile. Kommt aus `config.js` (OpenTofu), nicht aus dem Artefakt. Ressourcen heissen `tictactest-staging`. **U**                  | kein Banner, Titel "TicTacTest", Umgebung und Version in der Fusszeile, Ressourcen heissen `tictactest-prod` **U**                                                                                                                                                         |
| *Konfiguration: Woher?*                                  | `frontend/config.js` aus dem Repo (zeigt auf localhost)                                                                                                  | `config.js` von OpenTofu mit den staging-Adressen, GitHub-Environment `staging` **U**                                                                                                                                             | gleicher Mechanismus mit den prod-Werten, GitHub-Environment `production` **U**                                                                                                                                                                                            |
| *OpenTofu-State*                                         | keiner                                                                                                                                                     | eigener State **U**; als Remote-State mit Locking **K**                                                                                                                                                                         | eigener State, nie mit staging geteilt **U**; Remote-State **K**                                                                                                                                                                                                       |
| *Zugangsdaten und Isolation*                             | keine AWS-Credentials nötig                                                                                                                               | im Lab dieselben Credentials wie prod, getrennt nur durch Namen, State und Environment **U**; eigenes AWS-Konto pro Umgebung, OIDC statt gespeicherter Secrets **K**                                                            | wie staging **U**/**K**                                                                                                                                                                                                                                                |
| *Deployment-Zeitpunkt und Unterbrechung*                 | egal                                                                                                                                                       | jederzeit, abgebrochene Partien sind egal **U**                                                                                                                                                                                       | Neustart beendet laufende Partien: deployen, wenn wenig gespielt wird **U**; Blue-Green mit Draining **K**                                                                                                                                                             |
| *Überwachung*                                           | Entwicklerin, CI                                                                                                                                           | Rauchtest, Versionsprüfung, End-to-End-Test, Abnahme **U**                                                                                                                                                                           | Rauchtest und Versionsprüfung beim Deployment **U**; laufender Check auf `/version.txt` und eine Testpartie mit Alarm **K**                                                                                                                                         |
| *Kosten*                                                 | keine                                                                                                                                                      | rund 13 USD pro Monat; abbauen, wenn nicht gebraucht **U**                                                                                                                                                                            | rund 13 USD pro Monat, läuft durch (im Lab nur während der Session) **U**                                                                                                                                                                                                  |

### Was muss auf staging und prod identisch sein?

| Was                                                                                                                                                                    | Warum                                                                                                                                                   | Wie sichergestellt                                                                                                     |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| **Artefakt**: Jar und Frontend-Archiv desselben Tags, byte-gleich                                                                                                | Nur dann läuft auf prod genau, was auf staging abgenommen wurde. Ein neuer Build könnte andere Abhängigkeiten oder einen anderen Compiler erwischen. | Beide Umgebungen laden aus demselben GitHub-Release. prod bekommt nur Tags, die auf staging liefen.                    |
| **Betriebssystem**: AMI `al2023-ami-2023.12.20261117.0-…`                                                                                                     | Das AMI bestimmt auch das Paket-Repository und damit alle Paketversionen.                                                                               | eine OpenTofu-Konfiguration für beide, AMI-Name als Variable mit Default, pro Umgebung **nicht** überschrieben |
| **Java**: `java-25-amazon-corretto-headless` in derselben Paketversion                                                                                         | Laufzeitverhalten, Speicherbedarf                                                                                                                       | wie oben                                                                                                               |
| **ttyd 1.7.7** (gleiche Prüfsumme), **nginx** in derselben Version                                                                                        | ttyd entscheidet, ob man tippen kann (`--writable` seit 1.7), nginx das Weiterleiten des WebSockets                                                   | wie oben                                                                                                               |
| **Dienst und nginx-Konfiguration**: `deploy/tictactest.service`, `deploy/tictactest.nginx.conf`                                                              | Härtung, `--max-clients 8`, JVM-Optionen, CORS für `/version.txt`                                                                                 | dieselben Dateien, über `user_data` eingebettet                                                                     |
| **Netzwerk und Aufbau**: S3 Static Website für das Frontend, EC2 hinter Elastic IP mit Hostname, nginx auf 80, ttyd nur auf `127.0.0.1`, Region `us-east-1` | Cross-Origin-Abfrage, WebSocket über den Proxy, Web-Filter, Latenz                                                                                     | dieselbe OpenTofu-Konfiguration                                                                                        |
| **Instanztyp** `t2.micro`                                                                                                                                      | Der Speicher bestimmt, wie viele Partien gleichzeitig gehen.                                                                                            | gleicher Default; für staging nicht verkleinern                                                                       |
| **Deployment-Ablauf**: `deploy.yaml`, `scripts/deploy-*.sh`, Rauchtest                                                                                       | Ein erfolgreiches Deployment auf staging soll beweisen, dass das Deployment auf prod funktioniert.                                                      | ein Workflow mit der Umgebung als Eingabe, keine Kopie pro Umgebung                                                    |

Kontrolle gegen Drift: `tofu plan` muss für beide Umgebungen "No changes" melden. Keine Handänderungen auf den
Instanzen.

### Was darf oder muss sich unterscheiden?

| Was                                   | staging                    | prod                          | kommt aus                                                |
| ------------------------------------- | -------------------------- | ----------------------------- | -------------------------------------------------------- |
| Namen und Tags                        | `tictactest-staging`     | `tictactest-prod`           | Infrastruktur (Variable `environment`)                 |
| Adressen: Elastic IP, Buckets, URLs   | eigene                     | eigene                        | Infrastruktur, ans Frontend über `config.js`          |
| `backendUrl`, Umgebungsname, Banner | staging-Adresse, "staging" | prod-Adresse, "prod"          | Konfiguration (`config.js` von OpenTofu)               |
| Variablen und Secrets der Pipeline    | Environment `staging`    | Environment `production`    | Konfiguration (GitHub)                                   |
| Auslöser und Freigabe                | Tag `v*`, automatisch    | Knopf, Required Reviewers     | Pipeline                                                 |
| SSH                                   | offen für die eigene IP   | zu                            | Infrastruktur (`ssh_allowed_cidr` leer → keine Regel) |
| Log-Level **K**                 | DEBUG möglich             | INFO                          | Konfiguration (Umgebungsvariable der Unit)               |
| Daten **K**                     | Testdaten                  | echte Daten                   | Daten der Umgebung                                       |
| laufende Version                      | neuester Release-Kandidat  | zuletzt freigegebener Release | Promotion (zeitweise verschieden)                        |

Aus dem **Artefakt** kommt kein Unterschied. Ein Jar oder Frontend, das die staging-URL eingebaut hätte, müsste für
prod neu gebaut werden, und genau das wollen wir nicht. Der Instanztyp dürfte für prod grösser sein, wir halten ihn
aber gleich, damit Lasttests auf staging gelten.

### Wie verhindern wir, dass jemand auf prod testet und glaubt, auf staging zu sein?

1. **Sichtbar**: Banner "STAGING" in auffälliger Farbe und Umgebungsname im Titel. prod hat kein Banner, damit fällt
   der Unterschied sofort auf. Der Wert kommt aus `config.js`, also aus der Infrastruktur.
2. **Getrennte OpenTofu-Aufrufe**: ein Verzeichnis oder eine `.tfvars`-Datei mit eigenem State pro Umgebung, statt
   `tofu workspace`, bei dem man vergessen kann, welcher gerade ausgewählt ist. `scripts/env-from-tofu.sh` gibt aus,
   für welche Umgebung es die Variablen setzt.
3. **Kein prod als Standard**: Der manuelle Deploy-Workflow hat heute `production` fest. Künftig muss die Umgebung
   ausdrücklich gewählt werden, ohne Default. Deployments nach `production` brauchen eine Freigabe.
4. **Tests kennen prod nicht**: Lasttest und End-to-End-Test nehmen die URL aus dem Environment `staging` und brechen ab,
   wenn sie die prod-URL bekommen.
5. **Ressourcen beschriftet**: Namen und Tags mit der Umgebung, damit auch in der AWS-Konsole und im SSH-Prompt klar
   ist, wo man ist.
6. **Konzeptionell**: eigenes AWS-Konto und eigene Rolle pro Umgebung. Wer nur staging-Credentials hat, kann prod gar
   nicht erreichen. Im Learner Lab gibt es nur ein Konto.

## Teil 3: Szenarien

In den Tabellen steht, welche Version wo läuft. `main` ist der Stand des Branches, dev die Arbeit auf dem eigenen
Rechner. Fett ist, was sich im Schritt ändert.

### Szenario A: Normale Promotion

| Schritt | `main` | dev | staging | prod |
|---------|--------|-----|---------|------|
| Ausgangslage | v1.2.0 + 3 Commits | lokal | v1.2.0 | v1.2.0 |
| Tag `v1.3.0` auf `main`, Release baut Jar und Frontend-Archiv | **v1.3.0** | lokal | v1.2.0 | v1.2.0 |
| automatisches Deployment nach staging | v1.3.0 | lokal | **v1.3.0** | v1.2.0 |
| Abnahme auf staging bestanden | v1.3.0 | lokal | v1.3.0 ✓ | v1.2.0 |
| Promotion: Knopf mit `v1.3.0`, Freigabe | v1.3.0 | lokal | v1.3.0 | **v1.3.0** |

**Artefakt**: `tictactest-1.3.0.jar` und `tictactest-frontend-1.3.0.zip` aus dem GitHub-Release `v1.3.0`. Für prod wird
**nicht** neu gebaut. Nur so ist auf prod byte-genau das, was auf staging abgenommen wurde. Ein neuer Build könnte
andere Abhängigkeiten, einen anderen Compiler oder einen anderen Stand erwischen, und die Abnahme gälte nicht mehr. Die
Version steckt schon im Artefakt (Jar-Version und `version.json` aus dem Tag). Was sich zwischen den Umgebungen
unterscheidet, kommt aus `config.js` und den GitHub-Variablen, nicht aus dem Artefakt.

**Auslöser**:

| Wohin | Auslöser |
|-------|----------|
| CI | jeder Push, jeder Pull Request |
| GitHub-Release | Tag `v*` (ein Mensch entscheidet: das wird ein Release) |
| staging | automatisch nach dem Release, im selben Workflow |
| prod | manueller Knopf (Workflow "promote" mit dem Tag) und Freigabe im Environment `production`. Ein erfolgreicher Test auf staging macht den Release nur promotionsfähig, er deployt nicht selbst nach prod. |

**Entscheidungspunkte** (E1–E5):

```mermaid
flowchart LR
    PR["Pull Request"] --> E1{"E1: CI grün?<br/>Tests, Coverage, Mutation"}
    E1 -- ja --> M["Merge auf main"]
    M --> E2{"E2: Release?<br/>Tag v1.3.0 setzen"}
    E2 -- ja --> R["Release-Workflow<br/>baut Jar und Archiv einmal"]
    R --> S["Deploy staging"]
    S --> E3{"E3: Rauchtest und<br/>Versionsprüfung ok?"}
    E3 -- nein --> X1["Release bleibt auf staging stehen,<br/>alte Version läuft weiter"]
    E3 -- ja --> E4{"E4: Abnahme auf staging<br/>und Freigabe?"}
    E4 -- nein --> X2["abgelehnt: nie nach prod"]
    E4 -- ja --> P["Deploy prod<br/>dieselben Artefakte"]
    P --> E5{"E5: Rauchtest und<br/>Versionsprüfung ok?"}
    E5 -- nein --> X3["Umschalten abgebrochen,<br/>sonst Rollback"]
    E5 -- ja --> OK["v1.3.0 auf prod"]
```

Was an E1–E5 genau geprüft wird und wer entscheidet, legt das Testkonzept fest
([TEST_CONCEPT.md](TEST_CONCEPT.md), Auftrag 450-1).

### Szenario B: Abgelehnter Release

| Schritt | `main` | dev | staging | prod |
|---------|--------|-----|---------|------|
| Ausgangslage | v1.2.0 | lokal | v1.2.0 | v1.2.0 |
| Tag `v1.3.0` (nur Backend) | **v1.3.0** | lokal | **v1.3.0** | v1.2.0 |
| Abnahme abgelehnt, Korrektur auf `main` | **v1.3.0 + Korrektur** | lokal | v1.3.0 ✗ | v1.2.0 |
| Tag `v1.4.0` (Frontend, enthält Backend 1.3.0 mit Korrektur) | **v1.4.0** | lokal | **v1.4.0** | v1.2.0 |
| Abnahme bestanden, Promotion `v1.4.0` | v1.4.0 | lokal | v1.4.0 ✓ | **v1.4.0** (Backend und Frontend) |

`v1.3.0` kommt nie nach prod. Der Release bleibt auf GitHub bestehen (Tags werden nicht gelöscht oder verschoben), er
bekommt aber in den Release-Notes den Vermerk "auf staging abgelehnt".

**Was muss nach prod?** Beides. Auf prod läuft noch v1.2.0. Gegenüber v1.2.0 hat sich das Backend geändert (die
Änderungen aus 1.3.0 samt Korrektur) und das Frontend (aus 1.4.0). Dass v1.4.0 gegenüber v1.3.0 "nur das Frontend
ändert", spielt für prod keine Rolle, weil v1.3.0 dort nie lief.

**Funktioniert der Vergleich mit dem vorherigen Release-Tag noch?** Nein. `scripts/detect-changes.sh` vergleicht mit
dem nächsten Tag in der History, hier `v1.3.0`. Für staging stimmt das zufällig, weil dort v1.3.0 läuft. Für prod ist es
falsch: Wäre die Korrektur nicht im Backend gewesen (z. B. weil 1.3.0 aus einem anderen Grund abgelehnt wurde), meldet
der Vergleich `backend=false`, und prod bekäme das Frontend 1.4.0 zum Backend 1.2.0. Die Annahme "der vorherige Tag
läuft überall" gilt mit mehreren Umgebungen nicht mehr.

**Künftig**: Verglichen wird mit dem, was **in der Zielumgebung** läuft, und zwar für jeden Teil einzeln, denn Backend
und Frontend können verschiedene Versionen haben (das hatten wir schon: Backend 1.1.0, Frontend 1.2.0).

1. Laufende Versionen abfragen: `<backend_url>/version.txt` und `<frontend_url>/version.json`.
2. Zu Tags machen (`1.2.0` → `v1.2.0`) und je Teil `git diff --name-only v1.2.0 v1.4.0` mit den bisherigen Pfadregeln.
3. Ist eine Version nicht abfragbar (Instanz neu, 404), wird dieser Teil deployt.

Die Alternative "Promotion deployt immer beides" ist einfacher und genauso sicher, beendet aber bei jeder reinen
Frontend-Änderung alle laufenden Partien (Neustart des Dienstes). Wir wählen den Vergleich mit der laufenden Version.

### Szenario C: Hotfix

Auf prod läuft v1.2.0, die Web-Konsole stürzt bei einer bestimmten Eingabe ab. v1.3.0 ist auf staging in der Abnahme,
`main` hat schon unfertige Commits für v1.4.0.

| Schritt | `main` | dev | staging | prod |
|---------|--------|-----|---------|------|
| Ausgangslage | v1.3.0 + Commits für 1.4.0 | Arbeit an 1.4.0 | v1.3.0 (Abnahme) | v1.2.0 |
| Branch `hotfix/1.2.1` ab Tag `v1.2.0`, Fix und Regressionstest | unverändert | **Fix auf `hotfix/1.2.1`** | v1.3.0 | v1.2.0 |
| Tag `v1.2.1` auf `hotfix/1.2.1`, Release | unverändert | – | v1.3.0 | v1.2.0 |
| Hotfix auf staging prüfen (Abnahme 1.3.0 unterbrochen) | unverändert | – | **v1.2.1** | v1.2.0 |
| Promotion `v1.2.1` | unverändert | – | v1.2.1 | **v1.2.1** |
| `hotfix/1.2.1` per PR nach `develop` → `main` | **+ Fix** | – | v1.2.1 | v1.2.1 |
| Branch `hotfix/1.3.1` ab `v1.3.0`, `hotfix/1.2.1` hineinmergen, Tag `v1.3.1` | + Fix | – | **v1.3.1** (Abnahme neu) | v1.2.1 |
| Abnahme bestanden, Promotion `v1.3.1`, `hotfix/1.3.1` zurück nach `main` | **+ Merge 1.3.1** | – | v1.3.1 | **v1.3.1** |
| später: Tag `v1.4.0` auf `main` (enthält den Fix) | **v1.4.0** | – | **v1.4.0** | v1.3.1 |

```mermaid
gitGraph
    commit id: "1.2-a"
    commit id: "1.2-b" tag: "v1.2.0"
    branch hotfix/1.2.1
    checkout main
    commit id: "1.3-a"
    commit id: "1.3-b" tag: "v1.3.0"
    branch hotfix/1.3.1
    checkout main
    commit id: "1.4-a"
    commit id: "1.4-b"
    checkout hotfix/1.2.1
    commit id: "Fix + Test" tag: "v1.2.1"
    checkout main
    merge hotfix/1.2.1 id: "Fix nach main"
    checkout hotfix/1.3.1
    merge hotfix/1.2.1 id: "Fix nach 1.3" tag: "v1.3.1"
    checkout main
    merge hotfix/1.3.1 id: "1.3.1 nach main"
    commit id: "1.4-c" tag: "v1.4.0"
```

`develop` ist im Graphen weggelassen. Der Fix geht wie jede Änderung per PR über `develop` nach `main`.

**1. Von welchem Stand aus?** Vom Tag, der auf prod läuft: `v1.2.0`. Nur dann enthält der Hotfix genau v1.2.0 plus den
Fix, nichts anderes. Committet man den Fix auf `main` und erstellt einen Release, kämen v1.3.0 (noch nicht abgenommen)
und die unfertigen Commits für 1.4.0 mit nach prod. Der Hotfix bräuchte die ganze Abnahme von 1.3.0 und wäre nicht
mehr "sofort". Ausserdem müsste er eine Nummer über 1.3.0 bekommen, obwohl er inhaltlich 1.4.0-Code enthält.

**2. Versionsnummer und Tag**: `v1.2.1`, ein Patch auf 1.2.0 (Semantic Versioning: nur Fehlerbehebung, nichts Neues).
Der Tag sitzt auf dem Fix-Commit im Branch `hotfix/1.2.1`, **nicht** auf `main`. Dass es v1.3.0 schon gibt, ist kein
Problem: Versionsnummern geben den Inhalt an, nicht die Reihenfolge der Tags.

**3. Wo testen?** staging ist mit v1.3.0 belegt.

| Möglichkeit | Vorteile | Nachteile |
|-------------|----------|-----------|
| **staging kurz für den Hotfix verwenden**: v1.2.1 nach staging, prüfen, nach prod, danach v1.3.x zurück | prod-gleiche Umgebung, nichts Neues aufzubauen, in Minuten erledigt | Abnahme von 1.3.0 wird unterbrochen und muss neu beginnen; man muss daran denken, staging zurückzusetzen |
| **temporäre Hotfix-Umgebung**: gleiche OpenTofu-Konfiguration mit `environment = "hotfix"`, nach dem Test `tofu destroy` | staging bleibt unberührt, gleich aufgebaut wie prod | Aufbau und Einrichtung dauern einige Minuten, neue URL und GitHub-Variablen, zusätzliche Kosten im Lab-Budget |
| **nur lokal testen, dann direkt nach prod** (Rauchtest schützt vor dem Gröbsten) | am schnellsten | nicht prod-gleich (siehe Teil 1), genau das wollen wir mit staging vermeiden |
| **direkt auf prod**, Rollback bereit | keine | Spielende testen mit, bei einem schlechten Fix wird es schlimmer |

Entscheidung: **staging kurz für den Hotfix verwenden.** Der Aufbau unserer Umgebung ist billig, aber eine Abnahme
abzubrechen ist noch billiger, und der Hotfix ist dringend. Braucht eine Abnahme Tage (z. B. durch andere Personen), ist
eine temporäre Hotfix-Umgebung besser. **Danach** kommt auf staging nicht mehr v1.3.0, sondern v1.3.1 (v1.3.0 mit Fix),
und die Abnahme beginnt neu. v1.3.0 ohne Fix weiter abzunehmen wäre sinnlos, siehe Punkt 5.

**4. Zurück nach `main`**: PR `hotfix/1.2.1` → `develop` → `main`, gleich nach dem Release von v1.2.1. Gemergt, nicht
per Cherry-Pick: Dann ist `v1.2.1` ein Vorfahre von `main`, und das lässt sich prüfen (siehe Regeln in Teil 4). Der
Regressionstest für die abstürzende Eingabe kommt mit und schützt künftige Releases.

Vergisst man es, enthält der nächste Release, der nach prod geht (v1.3.x oder v1.4.0), den Fix nicht. Die Promotion
überschreibt v1.2.1, **der Fehler ist auf prod zurück**, obwohl er schon behoben war. Schutz: Die Promotion prüft
`git merge-base --is-ancestor <Tag auf prod> <neuer Tag>` und lehnt ab, wenn der laufende Release nicht im neuen
enthalten ist.

**5. Fix in v1.3.0 bzw. den nächsten Release**: v1.3.0 darf ohne Fix **nicht** nach prod, sonst kommt der Fehler zurück
(gleicher Grund wie bei 4). Zwei Wege:

- **v1.3.1**: Branch `hotfix/1.3.1` ab `v1.3.0`, `hotfix/1.2.1` hineinmergen, Tag `v1.3.1`, Abnahme auf staging neu.
  Richtig, wenn 1.3 bald nach prod soll.
- **1.3 überspringen**: v1.3.0 ablehnen, der nächste Release v1.4.0 kommt von `main` und enthält den Fix schon. Richtig,
  wenn 1.4.0 ohnehin bald fertig ist.

Wir nehmen standardmässig v1.3.1, weil der Inhalt von 1.3 sonst bis zum Ende von 1.4 warten müsste.

**6. Was im heutigen Release-Prozess geht davon aus, dass jeder Tag auf `main` liegt?** Vermutungen, geprüft wird in
324-3:

| Stelle | Vermutung |
|--------|-----------|
| `release.yaml`, Schritt "Tag must be on main" | **sicher**: bricht für `v1.2.1` ab (`git merge-base --is-ancestor "$GITHUB_SHA" origin/main`). Muss künftig auch Commits auf `hotfix/*` zulassen. |
| Änderungserkennung (`git describe … "$TAG^"`) | Für `v1.2.1` findet sie `v1.2.0`, das stimmt zufällig. Für `v1.3.1` findet sie `v1.3.0`, auf prod läuft aber `v1.2.1`. Für `v1.4.0` nach den Merges ist unklar, ob `git describe` `v1.3.1` oder einen anderen Tag findet (es nimmt den mit den wenigsten Commits Abstand). Gelöst durch den Vergleich mit der laufenden Version (Szenario B). |
| "Latest" auf GitHub | `v1.2.1` entsteht nach `v1.3.0` und wird vermutlich als "Latest" markiert, obwohl `v1.3.0` die höhere Version ist. Oder umgekehrt nach Semver. Sicher ist: "Latest" heisst nicht "läuft auf prod". Was auf prod läuft, zeigen `/version.txt` und der Deployment-Verlauf des Environments. |
| Changelog (`--generate-notes`) | Vergleicht vermutlich mit dem zuletzt erstellten Release (`v1.3.0`) statt mit `v1.2.0` und listet für `v1.2.1` falsche Änderungen. Eventuell `--notes-start-tag` nötig. |
| Release-Text "Seit vX" | kommt aus der Änderungserkennung, also dieselben Fehler wie dort |
| Environment `production` | erlaubt Tags `v*`, also auch `v1.2.1`. Sollte gehen. |
| `main.yaml`, Coverage-Historie | läuft nur auf `main`; der Hotfix-Branch erscheint dort erst nach dem Merge. Unkritisch. |

**Vergleich der Vorgehen** (Recherche):

| Vorgehen | So geht es | Passt zu uns? |
|----------|------------|---------------|
| **GitFlow, Hotfix-Branch** | `hotfix/*` ab dem Release-Tag in prod, Fix, Tag auf dem Hotfix-Branch, zurückmergen nach `main` und `develop` | Ja. Wir haben `develop` und `main` schon. Der Hotfix enthält nur den Fix, unfertiges bleibt draussen. Nachteil: mehr Branches und Merges, die man nicht vergessen darf. |
| **Trunk-based, Fix forward** | alles auf `main`, auch der Fix; `main` ist jederzeit releasefähig, unfertige Features sind hinter Feature-Flags versteckt | Nein, nicht heute: Bei uns ist `main` nicht jederzeit releasefähig (1.3.0 nicht abgenommen, 1.4.0 unfertig), und wir haben keine Feature-Flags. Mit beidem wäre es das einfachste Vorgehen. |
| **Release-Branches mit Cherry-Pick** | pro Release ein Branch `release/1.3`, Fixes kommen auf `main` und werden per Cherry-Pick in die Release-Branches übernommen | Zu schwer für ein Projekt dieser Grösse. Cherry-Picks erzeugen neue Commits, daher lässt sich nicht mehr per Git prüfen, ob ein Fix enthalten ist. |

**Entscheidung**: Hotfix-Branch ab dem Tag auf prod, Tag auf dem Hotfix-Branch, **mergen** statt cherry-picken.

### Szenario D: Rollback oder Hotfix?

Nach der Promotion von v1.4.0 auf prod tritt ein Fehler auf.

| Schritt | `main` | staging | prod |
|---------|--------|---------|------|
| Ausgangslage | v1.4.0 + Commits | v1.4.0 | v1.4.0, Fehler |
| Rollback: Deploy-Workflow mit `v1.3.1` nach production | unverändert | v1.4.0 | **v1.3.1** |
| Fehler auf staging nachstellen, Fix, Tag `v1.4.1` | **+ Fix** | **v1.4.1** | v1.3.1 |
| Promotion `v1.4.1` | – | v1.4.1 | **v1.4.1** |

**Rollback genügt**, wenn der Fehler mit v1.4.0 gekommen ist (v1.3.x hatte ihn nicht) und v1.3.x weiterlaufen darf:
Es fehlt nichts, was prod dringend braucht (z. B. ein Sicherheitsfix aus 1.4.0), und die Daten sind mit v1.3.x
verträglich. Ein Rollback ist auch der erste Schritt, wenn die Ursache noch unklar ist. Es behebt den Fehler nicht, es
schafft Zeit für den Fix, der danach regulär (oder als Hotfix) kommt.

**Hotfix braucht es**, wenn der Fehler auch in v1.3.x steckt, wenn v1.4.0 etwas enthält, das nicht wieder verschwinden
darf, oder wenn die Daten schon im neuen Format sind (siehe unten).

| | Rollback | Hotfix |
|---|----------|--------|
| Dauer | Deploy-Workflow, gemessen 30 bis 110 Sekunden; das Artefakt gibt es schon | Fix schreiben, PR, CI, Release, Test auf staging, Promotion. Unser Revert nach `v1.5.0` brauchte ohne staging rund 10 Minuten. |
| Risiko | klein bei TicTacTest: v1.3.x lief schon auf prod. Gross, sobald Daten im Spiel sind | höher: neuer Code unter Zeitdruck |

**Technisch**:

1. Actions → deploy → Run workflow, Umgebung `production`, Tag der letzten Version, die auf prod lief (`v1.3.1`, nicht
   blind `v1.3.0`; steht im Deployment-Verlauf des Environments).
2. Backend: Das Jar kommt aus dem GitHub-Release über den Artefakt-Bucket, die Instanz hat es meist noch unter
   `releases/1.3.1` (die letzten drei bleiben liegen). Rauchtest, Symlink `current` umsetzen, Neustart, Prüfung von
   `/version.txt`.
3. Frontend: Archiv aus dem Release, `aws s3 sync` mit frischen Zeitstempeln (seit #45 klappt das auch rückwärts),
   Prüfung von `version.json`.
4. Welche Teile? Wie bei jeder Promotion: verglichen mit der laufenden Version (Szenario B). Wer unsicher ist, wählt
   beide.

Die **Änderungserkennung** ist am Rollback nicht beteiligt, es entsteht kein neuer Tag. Danach läuft auf prod v1.3.1,
der letzte Tag in der History ist aber v1.4.0 und GitHub zeigt v1.4.0 als "Latest". Der nächste Release (v1.4.1) würde
heute mit v1.4.0 verglichen, prod braucht aber alles seit v1.3.1. Auch hier hilft nur der Vergleich mit der laufenden
Version.

**Mit Spielständen**: Hat v1.4.0 das Datenformat geändert und die gespeicherten Spielstände umgewandelt, kann v1.3.1 sie
nicht mehr lesen. Ein Rollback des Codes führt dann zu Abstürzen oder Datenverlust. Und was seit dem Deployment im
neuen Format gespeichert wurde, geht bei einem Zurückspielen des Backups verloren. Daraus folgt:

- Datenformate nur **abwärtskompatibel** ändern (Expand/Contract): v1.4.0 fügt Felder hinzu und schreibt so, dass v1.3.x
  es noch lesen kann. Erst ein späterer Release entfernt das Alte, wenn kein Rollback auf 1.3 mehr nötig ist.
- Vor jeder Migration ein Backup, die Migration auf staging mit einer Kopie realistischer Daten üben.
- Ist eine Änderung nicht abwärtskompatibel, gibt es nach der Migration keinen Rollback mehr, nur noch Fix forward.
  Das muss vor der Promotion bekannt sein.

## Teil 4: Unser Ablauf

### Promotion-Ablauf

```mermaid
flowchart TD
    D["dev: lokal entwickeln<br/>lokaler Build"] -->|"Push, PR"| CI{"CI<br/>(E1)"}
    CI -->|grün| DEV["Merge feature/* → develop → main"]
    DEV -->|"Tag vX.Y.0 auf main (E2)"| REL["Release-Workflow:<br/>Jar und Frontend-Archiv einmal bauen,<br/>GitHub-Release"]
    REL -->|"automatisch"| ST["staging: Deploy der geänderten Teile<br/>(Vergleich mit Version auf staging)"]
    ST --> E3{"E3: Rauchtest,<br/>Versionsprüfung"}
    E3 -->|ok| E4{"E4: Abnahme,<br/>End-to-End-Test"}
    E4 -->|bestanden| PROM["Knopf promote vX.Y.0<br/>prüft: Tag auf prod ist Vorfahre"]
    PROM --> APP{"Freigabe im Environment<br/>production"}
    APP -->|freigegeben| PR["prod: Deploy derselben Artefakte<br/>(Vergleich mit Version auf prod)"]
    PR --> E5{"E5: Rauchtest,<br/>Versionsprüfung"}
    E5 -->|ok| DONE["läuft auf prod"]
    E3 -->|Fehler| NO["bleibt stehen, alte Version läuft"]
    E4 -->|abgelehnt| NO2["Vermerk im Release,<br/>Korrektur → nächster Release"]
    E5 -->|Fehler| RB["alte Version läuft weiter<br/>oder Rollback"]
```

- **Artefakt**: Jar und Frontend-Archiv aus dem GitHub-Release, einmal gebaut, unverändert nach staging und prod.
- **Auslöser**: Push → CI, Tag → Release und staging, Knopf mit Freigabe → prod.
- **Entscheidungspunkte**: E1–E5. Was dort geprüft wird und wer entscheidet: Testkonzept ([TEST_CONCEPT.md](TEST_CONCEPT.md),
  Auftrag 450-1).

### Branching und Tagging

| Regel | |
|-------|---|
| Entwicklung | `feature/*`, `fix/*`, `docs/*` → PR nach `develop` → PR nach `main`, wie bisher. CI muss grün sein. |
| Release-Tags | `vX.Y.0` (neue Funktionen) **nur auf `main`**. |
| Hotfix-Branches | `hotfix/X.Y.Z`, abgezweigt vom Tag, der auf prod läuft (`hotfix/1.2.1` ab `v1.2.0`). Nur der Fix und ein Regressionstest. |
| Hotfix-Tags | `vX.Y.Z` (Patch) auf dem letzten Commit des Hotfix-Branches. Der Release-Workflow lässt Tags auf `main` und auf `hotfix/*` zu (Umsetzung in 324-3). |
| Zurück nach `main` | sofort nach dem Hotfix-Release: PR `hotfix/X.Y.Z` → `develop` → `main`, **mergen**, nicht squashen oder cherry-picken. Der Hotfix-Branch wird erst danach gelöscht. |
| Kandidat auf staging ohne Fix | `hotfix/X.Y.(Z+1)` ab seinem Tag, den Hotfix-Branch hineinmergen, neuer Tag, Abnahme neu. Oder den Kandidaten ablehnen und auf den nächsten Release von `main` warten. |
| Prüfung bei jeder Promotion | Der Tag, der auf prod läuft, muss Vorfahre des neuen Tags sein. Sonst fehlt ein Hotfix, und die Promotion bricht ab. |
| Tags | werden nie verschoben, gelöscht oder wiederverwendet. Ein abgelehnter Release behält seine Nummer, der nächste bekommt eine neue. |

### Hotfix-Weg

```mermaid
flowchart TD
    BUG["Fehlerbericht von prod"] --> Q{"Kam der Fehler mit<br/>dem letzten Release?"}
    Q -->|"ja, und Daten verträglich"| RB["Rollback auf die Version davor<br/>(Deploy-Workflow, Minuten)"]
    RB --> FIX2["Fix auf main → nächster Release<br/>über den normalen Weg"]
    Q -->|"nein, oder kein Rollback möglich"| BR["Branch hotfix/X.Y.Z<br/>ab dem Tag auf prod"]
    BR --> FIX["Fix + Regressionstest,<br/>Push → CI grün"]
    FIX --> TAG["Tag vX.Y.Z auf dem Hotfix-Branch<br/>→ Release"]
    TAG --> ST["staging kurz für den Hotfix<br/>(Abnahme des Kandidaten pausiert)"]
    ST --> OK{"Rauchtest und<br/>Prüfung des Fixes ok?"}
    OK -->|nein| FIX
    OK -->|ja| PROM["Promotion vX.Y.Z nach prod<br/>(Freigabe)"]
    PROM --> BACK["PR hotfix → develop → main<br/>(mergen)"]
    PROM --> CAND["Kandidat auf staging:<br/>Hotfix hineinmergen → neuer Patch-Tag<br/>→ staging, Abnahme neu"]
    BACK --> NEXT["nächste Promotion prüft:<br/>Hotfix-Tag ist Vorfahre"]
    CAND --> NEXT
```

### Rollback

- **Wann**: Der Fehler kam mit dem letzten Release, die Version davor darf weiterlaufen und die Daten sind verträglich.
  Sonst Hotfix.
- **Wohin**: auf die **letzte Version, die auf prod lief** (Deployment-Verlauf des Environments `production`), nicht auf
  den vorherigen Tag in Git und nicht auf "Latest".
- **Wie**: Deploy-Workflow von Hand, Umgebung `production`, dieser Tag, Freigabe. Dieselben Artefakte aus dem GitHub-Release,
  nichts wird neu gebaut. Rauchtest und Versionsprüfung wie bei jedem Deployment. Im Zweifel Backend und Frontend.
- **Danach**: Der fehlerhafte Release bekommt den Vermerk "auf prod zurückgerollt". Die Korrektur kommt als nächster
  Release oder als Hotfix ab der zurückgerollten Version. Die nächste Promotion vergleicht mit der Version, die nach dem
  Rollback läuft.
- **staging** bleibt beim fehlerhaften Release, um den Fehler dort nachzustellen.
- **Mit Daten** **K**: nur bei abwärtskompatiblem Datenformat. Sonst Fix forward, Backup nur als letzter Ausweg.

## Umsetzung: staging und prod (Auftrag 324-2)

Am 16.12.2026 umgesetzt, Learner Lab 198911 (Konto `767397788174`, `us-east-1`).

| | staging | prod |
|---|---|---|
| Spielen | <http://pztlwtybmnwz4rv4ngmpfuvni-qzgkvzswhdg2.s3-website-us-east-1.amazonaws.com> | <http://zflwegn0wjpioy8sweeeqw6sm-abxrndxj0cgx.s3-website-us-east-1.amazonaws.com> |
| Web-Konsole | <http://ec2-184-192-212-70.compute-1.amazonaws.com> | <http://ec2-100-56-145-72.compute-1.amazonaws.com> |
| OpenTofu | `infra/envs/staging` | `infra/envs/prod` |
| GitHub-Environment | `staging` | `prod` |

### Ansatz

| | Modul + Verzeichnis pro Umgebung | ein Root-Modul + `.tfvars` pro Umgebung | Workspaces |
|---|---|---|---|
| Aufbau | `infra/modules/tictactest` (alle Ressourcen), `infra/envs/staging` und `infra/envs/prod` rufen es auf | `tofu apply -var-file=staging.tfvars` | `tofu workspace select prod`, gleicher Code |
| State | eigene Datei im Verzeichnis der Umgebung | **ein** State für alle, ausser man setzt pro Umgebung `-backend-config` oder `-state`. Vergisst man das, ersetzt `apply` für prod die staging-Ressourcen. | pro Workspace getrennt |
| `tofu destroy` in der falschen Umgebung | Man muss im falschen Verzeichnis stehen (`-chdir=infra/envs/prod`). Der Pfad steht im Befehl. prod hat zusätzlich Löschschutz. | Falsche oder fehlende `-var-file` reicht: Mit einem gemeinsamen State zerstört man die Umgebung, die zuletzt angewendet wurde. | Der ausgewählte Workspace ist unsichtbar. `tofu destroy` ohne `tofu workspace show` trifft, was zuletzt ausgewählt war. |
| Unterschiede pro Umgebung | Argumente im Aufruf des Moduls, sichtbar im Code, z. B. kein SSH und Löschschutz für prod | Werte in `.tfvars`; `*.tfvars` ist bei uns ignoriert (IP-Adressen), also nicht im Repo | nur über `terraform.workspace` im Code, z. B. `terraform.workspace == "prod" ? … : …` |
| Bestehende Umgebung übernehmen | State ins neue Verzeichnis kopieren, Adressen ändern sich (`aws_instance.x` → `module.tictactest.aws_instance.x`): `moved`-Blöcke | einfachste Übernahme: Adressen bleiben gleich, State bleibt liegen | State in den Workspace `staging` verschieben (`tofu workspace new staging`, State hineinkopieren), Adressen bleiben |

**Entscheidung: Modul + Verzeichnis pro Umgebung.** Die Umgebung steht im Pfad jedes Befehls und nicht in einer Option oder
einem unsichtbaren Zustand. Die Unterschiede zwischen staging und prod sind im Code sichtbar und versioniert. Die Ressourcen
sind nur einmal beschrieben (im Modul). Provider, Variablen und Outputs liegen in `infra/envs/common/` und sind per Symlink
eingebunden, so bleibt pro Umgebung nur `main.tf` mit dem Aufruf des Moduls. Die Übernahme braucht `moved`-Blöcke, das ist
der grössere Aufwand, aber einmalig.

### Bestehende Umgebung wird staging

Vorgehen:

1. State sichern: `infra/terraform.tfstate` nach `infra/terraform.tfstate.pre-envs-2026-12-16` und zusätzlich ausserhalb
   des Repos kopiert (gleiche Prüfsumme, nicht in Git).
2. Ressourcen ins Modul verschoben, Root-Module `infra/envs/staging` und `infra/envs/prod` angelegt.
3. State nach `infra/envs/staging/terraform.tfstate` kopiert, `terraform.tfvars` (eigene IP für SSH) ebenfalls.
4. `infra/envs/staging/moved.tf`: ein `moved`-Block pro Ressource, z. B. `aws_instance.tictactest` →
   `module.tictactest.aws_instance.tictactest`. Das Key Pair hat jetzt `count` (prod hat keins), also `…aws_key_pair.tictactest[0]`.
   `moved` statt `tofu state mv`: Die Verschiebung steht im Code, `tofu plan` zeigt sie an, bevor etwas passiert.
5. `tofu plan`, geprüft, dann genau diesen Plan angewendet. Der alte State in `infra/` ist umbenannt
   (`terraform.tfstate.migrated-to-envs-staging`), damit niemand mehr damit arbeitet.

**Ohne `moved`-Blöcke** meldete `tofu plan`: "9 to add, 0 to change, 9 to destroy". OpenTofu hätte alles unter den neuen
Adressen neu erstellt und das Alte gelöscht: neue Instanz, neue Elastic IP, neue Buckets, also neue URLs, und beim Löschen
von `terraform_data.empty_buckets_on_destroy` wären die Buckets geleert worden.

**Mit `moved`-Blöcken**: "1 to add, 6 to change, 1 to destroy", angewendet in 57 Sekunden.

| Ressource | Änderung | Warum |
|---|---|---|
| Instanz `i-0764cfecf96a5a2fd` | in-place: Tags `Name=tictactest-staging`, `Environment`, `Project`; neue Security Group | Tags lassen sich ändern, die Instanz bleibt |
| Elastic IP, Key Pair | in-place: Tags | |
| beide Buckets | in-place: Tags (`awscc`) | |
| `config.js` | in-place: `environment: "staging"` | Hinweis "STAGING" im Frontend |
| Bucket Policy, `terraform_data` | nur verschoben | |
| **Security Group** | **ersetzt** (`tictactest-web` → `tictactest-staging-web`) | Name und Beschreibung einer Security Group lassen sich nicht ändern. Mit `create_before_destroy` entsteht zuerst die neue, die Instanz wechselt, dann wird die alte gelöscht. Keine Unterbrechung. |

**Wo wir eine Neuerstellung in Kauf nehmen**: nur bei der Security Group. Sie hat keinen Zustand, und mit
`create_before_destroy` merkt niemand etwas. Das Key Pair haben wir bei der Übernahme unter dem alten Namen `tictactest`
gelassen (Variable `key_pair_name`): Ein neuer Name hätte über `key_name` die **Instanz** ersetzt, und danach wäre keine
Version mehr gelaufen. Beim späteren Neuaufbau von staging (Isolation, unten) entstand es dann als `tictactest-staging`.
Tags sind überall in-place und kosten nichts.

Ergebnis: dieselbe Instanz, gleiche URLs, weiterhin 1.5.1, ein weiterer `tofu plan` meldet keine Änderungen.

### prod aufbauen

`tofu -chdir=infra/envs/prod apply`: 8 Ressourcen in 30 Sekunden (kein Key Pair). Danach `v1.5.1` von Hand deployt
(`source scripts/env-from-tofu.sh prod`, `scripts/deploy-backend.sh v1.5.1`, `scripts/deploy-frontend.sh v1.5.1`).

Der erste Versuch fürs Backend scheiterte: "Jar 1.5.1 startet nicht. Es läuft weiterhin: keine Version". Der SSM-Agent war
wenige Sekunden nach dem `apply` online, `user_data` hatte Java aber noch nicht installiert. Der Rauchtest hat das Umschalten verhindert.
Nach `cloud-init status --wait` lief das Deployment durch. Seither wartet `scripts/remote/install-backend.sh` selbst auf
`cloud-init`.

| Regel | Umsetzung |
|---|---|
| Getrennter State | `infra/envs/staging/terraform.tfstate` und `infra/envs/prod/terraform.tfstate`, beide nicht in Git |
| Eindeutige Namen und Tags | Präfix `tictactest-<umgebung>` (Instanz, Security Group, Elastic IP, Key Pair); Tags `Environment` und `Project` über `default_tags` des Providers an jeder `aws`-Ressource, an den `awscc`-Buckets explizit. Die Bucket-Namen vergibt AWS. |
| Keine Copy-Paste-Infrastruktur | Ressourcen nur in `infra/modules/tictactest`; pro Umgebung nur `main.tf` |
| Deployment erstellt keine Infrastruktur | Deploy-Skripte und Workflows kennen kein `tofu`; sie bekommen Instanz und Buckets als Variablen |

### Isolation

staging abgebaut und neu aufgebaut, während ein Skript prod alle 5 Sekunden abfragte (Frontend, `/version.txt`, Web-Konsole):

| Zeit (UTC) | |
|---|---|
| 07:23:20 | `tofu -chdir=infra/envs/staging destroy`: "9 to destroy" |
| 07:24:05 | fertig. `tofu -chdir=infra/envs/prod plan`: keine Änderungen |
| 07:24:41 | `tofu apply` für staging fertig: "9 to add", neue Instanz, neue URLs |
| 07:26:02 | GitHub-Variablen für staging neu gesetzt, `v1.5.1` deployt, Smoke-Test und Umgebungsprüfungen bestanden |

prod: 28 Abfragen von 07:23:20 bis 07:26:11, alle mit Frontend 200, Version 1.5.1 und Web-Konsole 200.

### GitHub Environments

| Wert | Art | Ablage | Begründung |
|---|---|---|---|
| `AWS_REGION`, `INSTANCE_ID`, `ARTIFACT_BUCKET`, `FRONTEND_BUCKET`, `BACKEND_URL`, `FRONTEND_URL` | Variable | Environment `staging` und `prod`, **gleiche Namen** | pro Umgebung verschieden, nicht geheim, im Log lesbar |
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` | Secret | Environment `staging` **und** `prod` (gleiche Werte) | siehe [deployment.md](deployment.md), Secrets-Konzept |
| State, `terraform.tfvars`, SSH-Schlüssel | gehört nicht nach GitHub | lokal | Die Pipeline braucht sie nicht |

- Eingerichtet mit `scripts/github-set-infra-vars.sh <staging|prod>` (liest die OpenTofu-Outputs der Umgebung und prüft,
  dass der Output `environment` zur verlangten Umgebung passt) und `scripts/github-set-aws-credentials.sh` (beide Environments).
- Beide Environments erlauben nur `main` und Tags `v*`. prod verlangt zusätzlich eine Freigabe (324-3).
- `release.yaml` deployt mit `environment: staging`, `deploy.yaml` nimmt die Umgebung als Eingabe. Der Deploy-Job ist für beide
  identisch, nur `environment:` unterscheidet sich.
- Workflow `environment-values.yaml` (Run workflow, Umgebung wählen) zeigt die Variablen der gewählten Umgebung, von den
  Secrets nur, ob sie gesetzt sind.

**Nach `tofu destroy` und `tofu apply` anpassen**: alle sechs Variablen ausser `AWS_REGION` (Instanz-ID, Buckets, URLs ändern
sich), den Link im README, und bei einer neuen Lab-Session die drei Secrets. Damit keiner vergessen geht, setzt
`scripts/github-set-infra-vars.sh` immer alle Variablen aus den Outputs, nie einzelne von Hand; der nächste Smoke-Test prüft
zudem, dass `config.js` auf die Adresse in `BACKEND_URL` zeigt. Ein vergessener Wert fällt beim nächsten Deployment auf.

### Unterschiede zwischen staging und prod

| Anforderung | Umgesetzt | Wie |
|---|---|---|
| Kein SSH von aussen auf prod | ja | `ssh_allowed_cidr = null`: keine Regel für Port 22, kein Key Pair. Im Notfall SSM. |
| Hinweis "STAGING" im Frontend | ja | `config.js` (von OpenTofu) enthält `environment`; `app.js` zeigt ausserhalb von prod ein Banner und den Namen im Titel. Das Artefakt ist für beide gleich. |
| Keine Debug-Ausgaben auf prod | teilweise | Logs nur auf der Instanz. Offen: Bei ungültiger Eingabe zeigt das Spiel einen Stacktrace (wird mit dem Hotfix in 324-3 behoben), nginx meldet seine Version im Header (`server_tokens off` würde die Einrichtung und damit beide Instanzen ändern). |
| prod-Instanz nicht versehentlich löschbar | ja | `disable_api_termination` (EC2-Löschschutz), Variable `termination_protection` nur für prod |
| Frontend-Dateien auf prod wiederherstellbar | nein | Ohne S3-Versioning. Jedes Frontend lässt sich aber aus seinem Release neu deployen, `config.js` mit `tofu apply`. |
| Instanzgrösse pro Umgebung | ja | `instance_type` im Aufruf des Moduls, für beide `t2.micro` |

**`lifecycle { prevent_destroy }` nur für prod?** Geht mit unserem Ansatz nicht: `lifecycle`-Argumente müssen feste Werte
sein, Variablen sind nicht erlaubt. Im Modul gilt es also für alle Umgebungen oder für keine. Man müsste die Ressource
doppelt beschreiben (Copy-Paste) oder `prevent_destroy` für alle setzen, dann liesse sich auch staging nicht mehr abbauen.
Deshalb der Löschschutz auf AWS-Seite: `disable_api_termination` ist ein normales Argument und lässt sich pro Umgebung
setzen. Ein `tofu destroy` auf prod bricht damit bei der Instanz ab (so dokumentiert, an prod nicht ausprobiert;
die Umgebungsprüfung kontrolliert, dass der Schutz an ist). Um prod bewusst abzubauen, zuerst im Modulaufruf
`termination_protection = false` setzen und anwenden.
