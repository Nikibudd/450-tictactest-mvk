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
