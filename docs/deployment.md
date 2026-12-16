# Deployment

TicTacTest läuft als Web-App in AWS (Learner Lab 198911, `us-east-1`), seit Auftrag 324-2 in zwei Umgebungen,
**staging** und **prod**, mit derselben Infrastruktur (siehe [environments.md](environments.md)). Die Infrastruktur
beschreibt OpenTofu in `infra/`. Welche Version läuft, bestimmt allein das Deployment.

Abläufe seit 324-3: [Pipeline mit staging und prod](#pipeline-mit-staging-und-prod), [Hotfix im Notfall](#hotfix-im-notfall-schritt-für-schritt),
[Rollback](#rollback-auf-prod).

```
Browser ──► Frontend: S3 Static Website (öffentlicher Bucket)
   │          index.html, app.js, … aus dem Release   +   config.js von OpenTofu
   │
   └──────► EC2 t2.micro, Elastic IP ── nginx :80 ── ttyd ── java -jar /opt/tictactest/current/tictactest.jar
                  ▲                       └─ /version.txt
                  │ SSM Run Command (kein SSH)
              Deploy-Skript ──► privater Artefakt-Bucket (Jars) ◄── Instanz liest über das Instance Profile
```

## Infrastruktur (`infra/`)

Seit 324-2 liegen die Ressourcen im Modul `infra/modules/tictactest/`, pro Umgebung ruft es ein Root-Modul auf:
`infra/envs/staging/` und `infra/envs/prod/` (je eigener State; Provider, Variablen und Outputs aus `infra/envs/common/`).

| Datei im Modul | Inhalt |
|-------|--------|
| `versions.tf` | benötigte Provider `aws` und `awscc`, Namen und Tags pro Umgebung |
| `variables.tf` | Region, Instanztyp, AMI-Name, Paketversionen, ttyd-Version und Prüfsumme, SSH-Zugang |
| `instance.tf` | Instanz, Elastic IP, Security Group, Key Pair, Instance Profile (data) |
| `user-data.sh.tftpl` | Einrichtung beim ersten Start: Java 25, nginx, ttyd, Dienst |
| `frontend.tf` | öffentlicher Bucket als Static Website, `config.js` |
| `artifacts.tf` | privater Bucket für die Jars |
| `outputs.tf` | URLs und alles, was ein Deployment braucht |

`deploy/tictactest.service` und `deploy/tictactest.nginx.conf` bettet `user_data` beim ersten Start ein.

### Instanz und Web-Konsole

- **Feste Adresse**: `aws_eip`. Die Instanz wird am Ende jeder Learner-Lab-Session gestoppt, die IP der
  Elastic IP bleibt. Das Frontend verwendet den Hostnamen der Elastic IP (`ec2-….compute-1.amazonaws.com`),
  nicht die IP: Der Web-Filter des Netzes, aus dem wir getestet haben, blockiert Seiten, die nur über eine IP-Adresse aufgerufen werden.
- **Laufzeitumgebung reproduzierbar**:
  - fester AMI-Name statt "neuestes Image" (ein neues AMI würde sonst bei `tofu plan` die Instanz ersetzen)
  - Paketversionen fest: `java-25-amazon-corretto-headless` und `nginx` mit `epoch:version-release`.
    Amazon Linux 2023 bindet das Paket-Repository zusätzlich an die Version des AMI.
  - ttyd ist nicht im Repository: feste Version von GitHub, `sha256sum -c` bricht bei falscher Prüfsumme ab
- **Dienst**: systemd-Unit `tictactest.service`, startet beim Booten (`enable`), als Benutzer `tictactest`,
  `Restart=always` nach einem Absturz.
- **Gleiche Version nach Neustart**: Das Deployment setzt den Symlink `/opt/tictactest/current` auf
  `/opt/tictactest/releases/<version>`. Er liegt auf der EBS-Disk, systemd startet nach dem Booten wieder dasselbe Jar.
- **Instance Profile**: Eigene IAM-Rollen sind im Learner Lab verboten. Die Instanz bekommt das vorhandene
  `LabInstanceProfile` (Rolle `LabRole`, enthält `AmazonSSMManagedInstanceCore` und S3-Zugriff).
  Auf der Instanz liegen keine Access Keys.

### Security Group

| Port | Quelle | Begründung |
|------|--------|------------|
| 80/tcp | `0.0.0.0/0` | nginx: Web-Konsole (HTTP + WebSocket) und `/version.txt`. Muss für alle Spielenden offen sein. |
| 22/tcp | eigene IP (`ssh_allowed_cidr`) | Fehlersuche per SSH. Für Deployments nicht nötig (SSM), könnte entfallen. |
| ausgehend | alle | Pakete, ttyd-Download, S3, SSM-Agent |

Port 7681 (ttyd) ist nicht offen, ttyd hört nur auf `127.0.0.1`.

### Frontend-Hosting

- Bucket als Static Website, Bucket-Policy erlaubt öffentliches `s3:GetObject`.
- **Konfiguration aus der Infrastruktur**: Nur OpenTofu kennt die Adresse der Instanz. Es schreibt deshalb
  `config.js` (`aws_s3_object` aus `frontend-config.js.tftpl`) mit `backendUrl` direkt in den Bucket.
  Das Frontend-Deployment schliesst `config.js` beim Hochladen und Löschen aus (`--exclude config.js`).
- **Nie in diesen Bucket**: Credentials, Secrets, `.tfstate`, `.tfvars`, private Schlüssel, Logs, Jars eines
  privaten Repos. Alles darin ist öffentlich lesbar.

### Learner-Lab-Besonderheit: Buckets über `awscc`

`aws_s3_bucket` schlägt im Learner Lab fehl: Der `aws`-Provider liest nach dem Erstellen jedes Buckets die
Object-Lock-Konfiguration, und eine Service Control Policy verbietet `s3:GetBucketObjectLockConfiguration`
(auch mit Provider 6.x). Die Buckets entstehen deshalb über `awscc_s3_bucket` (Cloud Control API).
Policy, Website-Konfiguration und Objekte verwaltet weiterhin der `aws`-Provider. Weil `awscc` kein
`force_destroy` kennt, leert ein `terraform_data` mit `local-exec`-Provisioner die Buckets bei `tofu destroy`.

### Artefakt-Bezug: privater S3-Bucket

Das Deploy-Skript kopiert das Jar aus dem GitHub-Release in den privaten Artefakt-Bucket
(`releases/<version>/tictactest.jar`), die Instanz holt es dort über das Instance Profile.

- **Privates Repository**: funktioniert unverändert. Die Instanz braucht keinen GitHub-Token, nur das Deploy-Skript
  (lokal `gh`, in GitHub Actions `GITHUB_TOKEN`). Ein direkter Download vom Release bräuchte bei einem privaten
  Repo einen Token auf der Instanz.
- **Nach Neustart**: Das Jar liegt bereits auf der Disk, `current` zeigt darauf. Der Bucket wird nur beim
  Deployment gebraucht.
- **Version wechseln**: Deploy-Skript mit anderem Tag, kein `tofu apply`.
- Gegenüber Kopieren per SSH: kein offener Port 22 und kein privater Schlüssel in der Pipeline nötig.

### Instanz einrichten vs. Applikation deployen

`user_data` installiert nur die Laufzeitumgebung und den Dienst, nicht das Jar. Würde `user_data` das Jar
herunterladen, wäre die Version Teil der Infrastruktur: Ein neuer Release ginge nur über `tofu apply`.
`user_data` läuft ausserdem nur beim ersten Start, eine Änderung würde eine laufende Instanz nicht neu einrichten.
Deshalb gilt `user_data_replace_on_change = true`: Eine geänderte Einrichtung ersetzt die Instanz, statt
stillschweigend nichts zu bewirken. Danach muss die aktuelle Version neu deployt werden.

## Outputs

```
tofu -chdir=infra output
```

| Output | Zweck | Vertraulich? |
|--------|-------|--------------|
| `frontend_url` | Hier wird gespielt | nein, öffentlich |
| `backend_url`, `version_url` | Web-Konsole, laufende Version | nein, öffentlich |
| `public_ip` | Adresse der Elastic IP | nein |
| `region`, `instance_id`, `frontend_bucket`, `artifact_bucket` | Ziele für das Deployment | nicht geheim, ohne AWS-Credentials nutzlos; nicht unnötig veröffentlichen |
| `ssh_command` | Zugang für Admins | nein, der private Schlüssel bleibt lokal |

Vertraulich sind die AWS-Credentials und der private SSH-Schlüssel. Sie sind keine Outputs.
Der State (`terraform.tfstate`) bleibt lokal und wird nicht committed.

## Deploy von Hand

Einmalig: Infrastruktur erstellen (Learner Lab gestartet, Credentials im Profil `learnerlab`).

```
cd infra/envs/staging                           # bzw. infra/envs/prod
cp terraform.tfvars.example terraform.tfvars    # nur staging: eigene IP für SSH eintragen
tofu init
tofu plan
tofu apply
cd ../../..
scripts/github-set-infra-vars.sh staging        # Variablen ins GitHub-Environment
```

Für jedes Deployment von Hand (normalerweise macht das die Pipeline):

```
source scripts/env-from-tofu.sh staging   # REPO, INSTANCE_ID, Buckets, URLs aus den Outputs; ohne Umgebung bricht es ab
scripts/deploy-backend.sh v1.0.0
scripts/deploy-frontend.sh v1.0.0
tofu -chdir=infra/envs/staging plan       # "No changes": Ein Deployment ändert die Infrastruktur nicht
```

`scripts/deploy-backend.sh <tag>`:

1. Jar aus dem GitHub-Release laden (`gh release download`) und in den Artefakt-Bucket kopieren
2. `aws ssm send-command` (`AWS-RunShellScript`) führt `scripts/remote/install-backend.sh` als root auf der Instanz aus:
   Jar aus dem Bucket holen, `version.txt` schreiben, **Rauchtest** (startet das Jar, fragt es nach dem ersten Zug?),
   Symlink `current` umsetzen, `systemctl restart tictactest`, alte Releases bis auf drei löschen
3. `/version.txt` abfragen, bis die neue Version erscheint (höchstens 2 Minuten), sonst Fehler

`scripts/deploy-frontend.sh <tag>`:

1. Frontend-Archiv aus dem Release laden und entpacken
2. `aws s3 sync … --delete --exclude config.js`: ersetzt das Frontend, löscht entfernte Dateien, lässt `config.js` stehen
3. `version.json` abfragen, bis die neue Version ausgeliefert wird, und prüfen, dass `config.js` noch da ist

### SSM oder SSH?

| | SSM Run Command | SSH |
|---|---|---|
| Zugang | AWS-Credentials, die die Pipeline ohnehin braucht | zusätzlich privater Schlüssel als Secret |
| Netzwerk | kein offener Port, der Agent verbindet sich nach aussen | Port 22 muss für die IPs von GitHub Actions offen sein (wechselnde Adressen) |
| Nachvollziehbarkeit | Befehl, Status und Ausgabe in der AWS-Konsole | nur im Workflow-Log |
| Nachteil | Agent und Instance Profile nötig, Ausgabe nur gekürzt, etwas langsamer | einfacher zu verstehen, direkte Ausgabe |

Entscheidung: SSM.

### Getestet

- Rauchtest: Ein Jar, das kein Jar ist, bricht das Deployment ab ("Invalid or corrupt jarfile"),
  SSM meldet `Failed`, die bisherige Version läuft weiter.
- Last: 8 gleichzeitige Spiele brauchen 322 MB, die 9. Verbindung lehnt ttyd ab.
- Release A (`v1.0.0`) und Release B (`v1.1.0`, Knopf "Neue Partie") von Hand deployt.
  Nach Release B meldet `tofu plan`: "No changes. Your infrastructure matches the configuration."

## Robustheit

### Einrichtung der Instanz ändern

Experiment: `Environment=LANG=C.UTF-8` in `deploy/tictactest.service` ergänzt.

- `tofu plan`: `aws_instance.tictactest must be replaced`, `user_data … # forces replacement`,
  `aws_eip.tictactest will be updated in-place`. "1 to add, 1 to change, 1 to destroy".
- Nach `tofu apply`: neue Instanz (`i-09f1…` → `i-0e5e…`), **gleiche IP und URL** (die Elastic IP wird
  der neuen Instanz zugeordnet). Nach rund einer Minute ist die Instanz eingerichtet und in SSM online.
- **Laufende Version: keine.** Die neue Instanz hat kein Jar, `/version.txt` liefert 404.
- Wieder herstellen: `scripts/github-set-infra-vars.sh` (neue Instanz-ID nach GitHub), dann Deploy-Workflow von Hand
  mit `v1.5.1`, nur Backend. Danach läuft 1.5.1 und `tofu plan` meldet keine Änderungen.

Eine Änderung an der Einrichtung ist also immer auch ein Deployment: Instanz-ID in GitHub aktualisieren und die
aktuelle Version erneut deployen. Ohne `user_data_replace_on_change` hätte OpenTofu die Instanz nur gestoppt und
gestartet, `user_data` wäre aber nicht noch einmal gelaufen: Die Änderung hätte nichts bewirkt.

### Learner-Lab-Session beenden und neu starten

Experiment am 25.11.2026: Lab beendet und neu gestartet, dazwischen nichts deployt.

- Die Instanz wurde um 08:24 UTC gestoppt und um 08:37 UTC wieder gestartet. Laut CloudTrail war es beide Male
  dieselbe Identität des Labs (`exec…`), nicht unsere Rolle.
- **Gleiche URL und IP** (Elastic IP), **gleiche Version** (1.5.1): Der Dienst lief 12 Sekunden nach dem Start der
  Instanz, als Benutzer `tictactest`, `current` zeigt weiterhin auf `releases/1.5.1`. Eine Partie ist über den
  WebSocket durchgespielt, `tofu plan` meldet keine Änderungen.
- Einschränkung: Nach dem ersten Neustart der Session war die Instanz 6 Minuten nach dem Stopp noch gestoppt, erst ein
  zweiter Neustart der Session brachte sie zurück. Die Ursache kennen wir nicht.
- Die Credentials der alten Session sind danach gesperrt (`voc-cancel-cred`), auch ein `tofu plan` braucht neue.

### `tofu destroy` und `tofu apply`

Am 25.11.2026 mussten wir das Lab wechseln, weil das bisherige abgelaufen war und wir eine neue Einladung erhielten.
Darum liefen `destroy` und `apply` in verschiedenen AWS-Konten, nicht im selben. Die geänderten Werte wären im selben
Konto die gleichen, ausser der Kontonummer.

- `tofu destroy`: "9 to destroy", nach 29 Sekunden fertig, inklusive Leeren der Buckets. In `us-east-1` blieben keine
  Elastic IP, Volumes oder Buckets übrig.
- `tofu apply` mit leerem State: "9 to add", rund 30 Sekunden, ein weiterer Plan meldet keine Änderungen.
- **Geändert haben sich**: Instanz-ID, Elastic IP und damit `backend_url`, `version_url` und `ssh_command`, beide
  Bucket-Namen und damit `frontend_url`. Gleich bleiben Region, AMI-Name, Paketversionen und SSH-Schlüssel.
- **In GitHub anpassen**: alle Variablen ausser `AWS_REGION` (`scripts/github-set-infra-vars.sh`) und, wenn neue
  Credentials nötig sind, die drei Secrets (`scripts/github-set-aws-credentials.sh`). Ausserdem den Link im README.
- **Version wiederherstellen**: Sobald die Instanz eingerichtet ist, Deploy-Workflow mit `v1.5.1`, Backend und Frontend
  ([Lauf](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/45579935103), 26 Sekunden). Danach zeigen beide
  1.5.1, eine Partie ist durchgespielt und `tofu plan` bleibt ohne Änderungen. `config.js` mit der neuen Adresse hat
  OpenTofu geschrieben, das Frontend-Deployment hat sie nicht angetastet.
- Das Konto vom 18.11.2026 war zu diesem Zeitpunkt nicht mehr zugänglich (Instanz nicht auffindbar, Buckets `403`).
  Dort konnten wir nicht mehr aufräumen. Lehre: `tofu destroy` ausführen, solange das Lab noch offen ist.

## Automatisches Deployment

> Stand Web-App-Auftrag 3 mit nur einer Umgebung. Seit 324-3 gilt [Pipeline mit staging und prod](#pipeline-mit-staging-und-prod).

```
Tag v1.2.0 ─► release.yaml
               ├─ changes    Tag auf main? Vergleich mit dem vorherigen Tag v* → backend=true|false, frontend=true|false
               ├─ ci         Build (Jar-Version aus dem Tag), Tests, Mutation, Coverage
               ├─ release    GitHub-Release mit Jar und Frontend-Archiv
               └─ deploy ──► deploy.yaml (nur wenn backend oder frontend geändert)
                              ├─ Release vorhanden? AWS-Credentials gültig?
                              ├─ scripts/deploy-backend.sh   (wenn backend)   → prüft /version.txt
                              └─ scripts/deploy-frontend.sh  (wenn frontend)  → prüft version.json

Actions → deploy → Run workflow (Tag, Backend ja/nein, Frontend ja/nein) ─► deploy.yaml
```

- **Nur bei einem Release**: `release.yaml` startet nur bei Tags `v*`. Ein Push auf `main` startet `main.yaml`
  (CI und Coverage-Historie), das kein Deployment kennt.
- **Nur Release-Artefakte**: `deploy.yaml` lädt Jar und Frontend-Archiv aus dem GitHub-Release, es baut nichts.
- **Keine Infrastruktur**: Die Pipeline kennt kein `tofu`. Sie bekommt Instanz-ID, Buckets und URLs als
  GitHub-Variablen. `tofu apply` läuft nur lokal.
- **Keine parallelen Deployments**: `concurrency: deploy-production` mit `cancel-in-progress: false`.
  Ein zweites Deployment wartet, bis das erste fertig ist. GitHub hält höchstens ein wartendes Deployment;
  kommt ein drittes dazu, wird das wartende verworfen.
- **Dieselben Skripte wie von Hand**: Die Pipeline ruft `scripts/deploy-backend.sh` und `scripts/deploy-frontend.sh`
  auf. Was lokal funktioniert, funktioniert auch in der Pipeline.

## Secrets-Konzept

### Welche Zugangsdaten braucht die Pipeline?

| Wert | Art | Herkunft | Gültigkeit | Ablage |
|------|-----|----------|------------|--------|
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` | **Secret** | Learner Lab, "AWS Details" | bis zum Ende der Lab-Session (max. 4 h) | Environment-Secret in `staging` **und** `prod` (gleiche Werte) |
| `GITHUB_TOKEN` | Secret | automatisch von GitHub pro Lauf | nur während des Laufs | nichts zu tun, nur `contents: read` |
| `AWS_REGION`, `INSTANCE_ID`, `ARTIFACT_BUCKET`, `FRONTEND_BUCKET`, `BACKEND_URL`, `FRONTEND_URL` | **Variable** | OpenTofu-Outputs der Umgebung | bis zum nächsten `tofu destroy` dieser Umgebung | Environment-Variable in `staging` und in `prod`, gleiche Namen, verschiedene Werte |
| State, `terraform.tfvars` (eigene IP), privater SSH-Schlüssel | gehört **nicht** nach GitHub | lokal | | Die Pipeline braucht sie nicht: kein `tofu` in der Pipeline, Deployment über SSM |

Kein SSH-Schlüssel: Das Deployment läuft über SSM, die Instanz holt das Jar selbst über ihr Instance Profile.

**Secrets vs. Variables**: Secrets sind verschlüsselt, lassen sich nach dem Speichern nicht mehr lesen und
werden in Logs als `***` maskiert. Variables sind Klartext und in Logs sichtbar. Alles, womit man auf das
AWS-Konto zugreifen kann, ist ein Secret. Adressen und Namen, die nur zusammen mit den Credentials nützen und
ohnehin in den Outputs stehen, sind Variables. So bleiben sie lesbar und man sieht im Log, wohin deployt wurde.

**Environment statt Repository**: Secrets und Variables liegen in den GitHub-Environments `staging` und `prod`.
Beide lassen nur `main` und Tags `v*` zu. Ein Workflow auf einem Feature- oder Hotfix-Branch kann die Credentials nicht
verwenden.

**Credentials doppelt statt als Repository-Secret**: Im Learner Lab liegen beide Umgebungen im selben Konto, die
Credentials sind also gleich. Als Repository-Secret stünden sie aber jedem Workflow auf jedem Branch zur Verfügung, auch
einem Feature-Branch, den noch niemand geprüft hat. Als Environment-Secret gilt die Branch-Regel der Environments. Den
Preis (zweimal setzen) zahlt `scripts/github-set-aws-credentials.sh`. In einem echten Setup hätten die Umgebungen eigene
Konten und damit ohnehin verschiedene Credentials (bzw. eigene OIDC-Rollen).

### Einrichten und erneuern

```
scripts/github-set-infra-vars.sh <staging|prod>  # nach tofu apply: Environment, Schutzregeln, Variablen aus den Outputs
scripts/github-set-aws-credentials.sh            # nach jedem "Start Lab": Credentials in beide Environments
```

Die Credentials gehen über stdin an `gh secret set`, sie stehen weder in der Kommandozeile noch in der History.
Das Skript verwendet fest das Profil `learnerlab` und ignoriert `AWS_PROFILE`: Das zeigt in der eigenen Shell
unter Umständen auf ein ganz anderes Konto. Genau das ist uns beim ersten Einrichten passiert: Für etwa eine Minute
lagen die Werte eines fremden Profils im Environment, bevor wir sie überschrieben haben. Kein Workflow hatte
sie verwendet, weil der Deploy-Workflow noch nicht existierte.

### Abgelaufene Credentials

Die Learner-Lab-Credentials laufen mit jeder Session ab. Es gibt keinen Weg, sie automatisch zu erneuern:
Nur wer im Learner Lab eingeloggt ist, bekommt neue.

- **Erkennen**: Der erste Schritt im Deploy-Job ist `aws sts get-caller-identity`. Mit abgelaufenen Credentials
  schlägt er mit einer klaren Meldung fehl, bevor etwas deployt wird. Der Release selbst entsteht trotzdem.
- **Nachdeployen**: Lab starten, `scripts/github-set-aws-credentials.sh`, dann im fehlgeschlagenen Lauf
  "Re-run failed jobs". Ein Re-Run liest die Secrets neu. Alternativ den Deploy-Workflow von Hand mit dem Tag starten.
- **Getestet** am 25.11.2026 mit den Credentials vom 18.11.2026:
  [Lauf](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/45570305655), Versuch 1 scheitert bei "Check AWS
  credentials" mit `InvalidClientTokenId` und unserem Hinweis, beide Deploy-Schritte sind übersprungen. Versuch 2
  ("Re-run failed jobs" mit neuen Credentials und Variablen) deployt 1.5.1.
- Die Instanz selbst ist nicht betroffen: Sie läuft mit dem Instance Profile, dessen Credentials AWS laufend erneuert.

### Wer kann die Secrets sehen oder benutzen?

- **Sehen**: niemand, auch nicht die Repo-Besitzerin. Man kann sie nur überschreiben oder löschen.
- **Benutzen**: Jobs, die im Environment `staging` oder `prod` laufen, also nur auf `main` oder einem Tag `v*`;
  für `prod` erst nach der Freigabe.
  Wer auf `main` pushen oder Tags setzen darf, kann einen Workflow schreiben, der sie benutzt.
- **Logs**: GitHub maskiert Secret-Werte. Abgeleitete Werte (z. B. Base64 eines Secrets) erkennt es nicht.
  Deshalb geben die Skripte nie Credentials aus, und `set -x` kommt in den Deploy-Skripten nicht vor.
  Die Logs haben wir nach den Läufen kontrolliert.
- **Forks und Pull Requests**: Workflows aus Forks bekommen keine Secrets. Pull Requests aus dem eigenen Repo laufen
  auf ihrem Branch, und der darf das Environment nicht benutzen.

### Schaden und Reaktion

Mit den Learner-Lab-Credentials kann man im Lab-Konto alles tun, was die Rolle `voclabs` darf: Instanzen starten
(Kosten, Budget des Labs aufgebraucht), Buckets löschen, unsere Instanz übernehmen. Der Schaden ist auf das
Sandbox-Konto und höchstens die Dauer der Session begrenzt.

Reaktion: Lab-Session beenden (macht die Credentials ungültig), in AWS nach fremden Ressourcen suchen,
im Learner Lab "Reset" falls nötig, Infrastruktur mit `tofu apply` neu aufbauen, neue Credentials setzen.
In einem echten Konto: Schlüssel sofort deaktivieren, CloudTrail auswerten, Schlüssel ersetzen.

### Im echten Unternehmen: OIDC

Ohne Learner-Lab-Einschränkungen speichert man gar keine AWS-Credentials in GitHub. GitHub Actions bekommt pro
Lauf ein signiertes OIDC-Token, das Repository, Branch/Tag und Environment enthält. In AWS vertraut eine
IAM-Rolle diesem Identity Provider nur für `repo:Nikibudd/450-tictactest-mvk:environment:production`.
`aws-actions/configure-aws-credentials` tauscht das Token gegen kurzlebige Credentials (z. B. 1 Stunde).
Es gibt nichts, was ablaufen, rotiert oder gestohlen werden müsste. Im Learner Lab geht das nicht, weil wir
weder Identity Provider noch IAM-Rollen anlegen dürfen.

## Änderungen zwischen Releases erkennen

> Stand Web-App-Auftrag 3 mit nur einer Umgebung. Seit 324-3 gilt [Pipeline mit staging und prod](#pipeline-mit-staging-und-prod).

`scripts/detect-changes.sh <tag>` (Job `changes` in `release.yaml`):

| Pfad | gehört zu | Begründung |
|------|-----------|------------|
| `src/main/`, `build.gradle`, `settings.gradle`, `gradle.properties`, `gradle/`, `gradlew*` | Backend | landet im Jar oder bestimmt, wie es gebaut wird |
| `frontend/` | Frontend | Inhalt des Frontend-Archivs |
| `src/test/`, `docs/`, `README.md` | weder noch | ändern kein Artefakt |
| `.github/workflows/`, `scripts/` | weder noch | Werkzeuge des Deployments, kein Artefakt. Gilt eine Änderung auch für die laufende Version, deployt man von Hand neu |
| `infra/`, `deploy/` | weder noch | Infrastruktur: `tofu apply` lokal, nicht die Pipeline |

`build.gradle` zählt zum Backend, auch wenn sich nur eine Test-Abhängigkeit ändert. Lieber einmal zu viel deployen
als eine Änderung am Jar zu verpassen.

- **Vergleich mit dem vorherigen Release-Tag, nicht mit dem letzten Commit**: Ein Release fasst alle Commits seit dem
  letzten Release zusammen. Ändert der erste Commit das Backend und der letzte nur die Doku, muss das Backend trotzdem
  deployt werden. Der Vorgänger ist der nächste Tag `v*` in der History: `git describe --tags --abbrev=0 --match 'v*' "$TAG^"`.
  Dafür braucht `actions/checkout` `fetch-depth: 0`.
- **Erster Release**: Es gibt keinen vorherigen Tag, also wird beides deployt.
- **Warum nicht der `paths`-Filter von GitHub Actions?** Bei Tag-Pushes wertet GitHub `paths` gar nicht aus. Ausserdem
  vergleicht der Filter mit dem vorherigen Push, nicht mit dem vorherigen Release, und er kann nur den ganzen
  Workflow starten oder nicht, aber nicht "nur Backend" und "nur Frontend" unterscheiden.
- Getestet in einem Wegwerf-Repo mit fünf Tags (erster Release, nur Frontend, nur Backend, beides, nur Doku):
  Alle fünf Ergebnisse stimmen.

## Backend und Frontend im Betrieb

**Spielende während eines Neustarts**: `systemctl restart tictactest` beendet ttyd und damit alle Java-Prozesse.
Laufende Partien brechen ab, das Terminal zeigt "Press ⏎ to Reconnect", und Enter startet eine neue Partie mit der
neuen Version. Verhindern liesse sich das z. B. so: Die neue Version startet als zweiter Dienst auf einem anderen
Port, nginx leitet neue Verbindungen dorthin um, und der alte Dienst wird erst beendet, wenn seine letzte Partie
fertig ist (Blue-Green mit Draining). Oder man deployt nur zu Zeiten ohne Spielende.

**Woher weiss die Instanz nach einem Neustart, welche Version sie starten soll?** Aus dem Symlink
`/opt/tictactest/current` auf der EBS-Disk. Ein Stopp des Learner Labs löscht die Disk nicht.

**Frontend-Konfiguration**: Würde das Frontend-Deployment `config.js` löschen (z. B. `aws s3 sync --delete` ohne
`--exclude config.js`), wüsste die Seite nicht mehr, wo die Web-Konsole ist: `app.js` bricht mit
"Cannot read properties of undefined" ab, das Terminal bleibt leer. Schutz in drei Schichten:

1. `config.js` aus dem Repo zeigt auf localhost und wird nie hochgeladen (`--exclude config.js` bei `sync`).
2. `--exclude` schützt die Datei auch vor `--delete`.
3. Nach jedem Frontend-Deployment prüft das Skript, dass `config.js` noch ausgeliefert wird. Fehlt sie,
   stellt `tofu apply` sie wieder her.

## Gezielt eine Version deployen

> Stand Web-App-Auftrag 3 mit nur einer Umgebung. Seit 324-3 gilt [Pipeline mit staging und prod](#pipeline-mit-staging-und-prod).

Actions → **deploy** → Run workflow → Tag eingeben (z. B. `v1.3.0`), Backend und Frontend an- oder abwählen.
Oder: `gh workflow run deploy.yaml -f tag=v1.3.0`.

| Test | Ergebnis |
|------|----------|
| Rollback `v1.4.0` → `v1.3.0` | Erster Versuch [fehlgeschlagen](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44288714978): Die Prüfung meldete "Frontend meldet '1.4.0' statt 1.3.0". Ursache: `aws s3 sync` lädt nur Dateien hoch, die grösser oder neuer sind. Die Dateien des älteren Releases waren älter als die im Bucket, `version.json` gleich gross, also blieb sie stehen. Behoben mit `unzip -DD` (Zeitstempel auf jetzt, #45). Danach [Rollback auf 1.3.0](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44290387190) erfolgreich, Backend und Frontend zeigen 1.3.0. Die Prüfung im Workflow hat den Fehler gefunden, bevor ihn jemand im Browser bemerkt hätte. |
| Kaputter Release `v1.5.0` (Jar mit falscher `Main-Class`, Tests grün) | [Deployment schlägt fehl](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44292404589): "Could not find or load main class … Jar 1.5.0 startet nicht. Es läuft weiterhin: 1.4.0". Der Rauchtest läuft vor dem Umschalten, die Spielenden merken nichts. Behoben mit Revert und [`v1.5.1`](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44293819300), rund 10 Minuten nach dem Fehlschlag (PR, CI, Release). Ein Rollback war nicht nötig, weil 1.4.0 nie gestoppt wurde. Ohne Rauchtest wäre die Seite kaputt gewesen, bis ein Rollback per Deploy-Workflow (gemessen 30 bis 110 Sekunden) durch ist. |
| Instanz ersetzt (siehe Robustheit) | Instanz-ID nach GitHub, dann [Deploy `v1.5.1`](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44294651346) |

## Nachweis der Trennung

| Release | Änderung | Lauf | Backend | Frontend |
|---------|----------|------|---------|----------|
| `v1.2.0` | nur Frontend: grüne Akzentfarbe | [44284933798](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44284933798) | bleibt 1.1.0 | 1.1.0 → **1.2.0** |
| Push auf `main` | `PerfectPlayer` in `main()` gemergt, ohne Tag | [main.yaml 44286086469](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44286086469): nur CI und Coverage-Historie | bleibt 1.1.0 | bleibt 1.2.0 |
| `v1.3.0` | nur Backend: `PerfectPlayer` statt `GreedyPlayer` | [44286515029](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44286515029), Schritt "Deploy frontend" übersprungen | 1.1.0 → **1.3.0** | bleibt 1.2.0 |
| `v1.4.0` | beides: Begrüssung im Spiel, Hinweis in den Regeln | [44288156673](https://github.com/Nikibudd/450-tictactest-mvk/actions/runs/44288156673) | → **1.4.0** | → **1.4.0** |

Die Logs aller Läufe enthalten keine Credentials: GitHub maskiert sie (`***`), und eine Suche nach typischen
Mustern (`ASIA…`, Session-Token-Präfix) findet nichts.

## Reflexion und Ausblick

### Weg einer Änderung

```
Backend-Änderung (z. B. src/main/…)
  feature/* ──PR──► develop ──PR──► main ──► git tag v1.6.0
     CI             CI             CI          release.yaml: changes (backend=true) → CI → Release (Jar + Archiv)
                                                 → deploy: Jar → Artefakt-Bucket → SSM → Rauchtest → Symlink → Neustart
                                                 → /version.txt == 1.6.0 ?  ✓ fertig  ✗ Workflow rot, alte Version läuft

Frontend-Änderung (frontend/…)
  feature/* ──PR──► develop ──PR──► main ──► git tag v1.6.0
                                               release.yaml: changes (frontend=true) → CI → Release
                                                 → deploy: Archiv → s3 sync --delete --exclude config.js
                                                 → version.json == 1.6.0 ? config.js noch da ?
```

### Automatisiert und manuell

| automatisiert | manuell |
|---------------|---------|
| Build, Tests, Release mit Artefakten | Tag setzen (bewusste Entscheidung für einen Release) |
| Erkennen, was sich geändert hat | `tofu plan`/`tofu apply` bei Änderungen an `infra/` oder `deploy/` |
| Deployment nur der geänderten Teile, Rauchtest, Versionsprüfung | Learner Lab starten, Credentials nach GitHub (`scripts/github-set-aws-credentials.sh`) |
| Rollback per Knopf | Variablen nach GitHub nach jedem `apply`, das Adressen ändert (`scripts/github-set-infra-vars.sh`) |

### Mehrere Umgebungen

Damit dieselbe Infrastruktur dreimal existieren kann:

- eine Variable `environment` (`dev`, `staging`, `prod`), die in Namen und Tags einfliesst (`tictactest-${var.environment}`)
- ein eigener State pro Umgebung: getrennte Verzeichnisse mit eigenem `backend`, oder `tofu workspace`.
  Mit nur einem State würde `apply` für staging die prod-Instanz ersetzen.
- pro Umgebung eine `.tfvars`-Datei: Instanztyp, Anzahl Instanzen, erlaubte SSH-Quelle, evtl. Region oder Konto
- eigene GitHub-Environments `dev`, `staging`, `production` mit je eigenen Variablen (und in einem echten Konto
  je eigener OIDC-Rolle)

**Gleich** pro Umgebung: die Konfiguration selbst (Module), AMI, Paket- und ttyd-Versionen, Dienst, nginx.
**Verschieden**: Grösse (`t2.micro` vs. grösser, evtl. mehrere Instanzen hinter einem Load Balancer), Adressen
und Domains, Buckets, Zugangsrechte, ob SSH überhaupt offen ist.

### Promotion-Strategie

```
merge auf main ──► dev       automatisch bei jedem Merge, der CI besteht (Artefakt als Pre-Release, z. B. v1.6.0-rc.1)
                     │  Smoke-Test + End-to-End-Test gegen dev (Partie über WebSocket spielen, Version prüfen)
                     ▼
Tag v1.6.0 ─────► staging   automatisch, dasselbe Artefakt wie in dev
                     │  End-to-End-Tests, Lasttest (wie viele Partien gleichzeitig?), manuelle Abnahme
                     ▼
Knopf "promote" ─► prod     GitHub Environment "production" mit Required Reviewers: jemand anderes gibt frei
```

- **Dasselbe Artefakt**: Jede Umgebung bekommt das Jar und das Archiv des Releases, nichts wird neu gebaut. Nur so ist
  das, was in prod läuft, genau das, was in staging getestet wurde. Ein neuer Build könnte andere Abhängigkeiten oder
  einen anderen Compiler erwischen. Pro Umgebung unterscheidet sich nur die Konfiguration (`config.js`, Variablen),
  und die kommt aus der Infrastruktur, nicht aus dem Artefakt.
- **Auslöser**: Push/Merge → dev, Tag → staging, manueller Knopf mit Freigabe → prod. Ein erfolgreicher Test in einer
  Umgebung macht den Release für die nächste verfügbar, deployt aber nicht automatisch nach prod.
- **Prüfung vor der nächsten Umgebung**: unser Rauchtest und die Versionsabfrage reichen für dev. Für staging → prod
  braucht es einen End-to-End-Test, der durch nginx und ttyd eine echte Partie spielt (wie unser WebSocket-Skript
  beim Testen), und einen kurzen Lasttest.
- **Wer darf nach prod?** Nur wer im GitHub Environment `production` als Reviewer eingetragen ist. Die Secrets für prod
  sind nur in diesem Environment, also kann kein anderer Workflow sie benutzen.
- **Änderungserkennung bei mehreren Umgebungen**: Der Vergleich "seit dem vorherigen Tag" geht davon aus, dass der
  vorherige Release auch läuft. Hinkt staging zwei Releases hinterher, muss mit dem Release verglichen werden, der
  *in dieser Umgebung* läuft. Diesen fragt man direkt ab (`/version.txt`, `version.json`) statt aus der Git-History
  abzuleiten: deployed-Version der Umgebung → Tag → `git diff`. Oder einfacher: Promotion deployt immer beide Teile,
  das ist bei wenigen kleinen Artefakten billiger als jeder Fehler beim Erkennen.

## Pipeline mit staging und prod

Seit Auftrag 324-3. Regeln: Jeder Release landet automatisch auf staging. Nach prod kommt nur, was die Gates aus dem
Testkonzept ([TEST_CONCEPT.md](TEST_CONCEPT.md), Abschnitt 10) bestanden hat, mit denselben Artefakten. Ein Push auf `main`
deployt nichts. Pro Umgebung wird nur deployt, was sich gegenüber der **dort laufenden** Version geändert hat.

```
Tag vX.Y.Z ─► release.yaml
               ├─ check     Tag auf main oder hotfix/*? Vorgänger für den Changelog, "Latest" nur für die höchste Version
               ├─ ci        Build mit der Version aus dem Tag, Tests, Mutation, Coverage                         (G2)
               ├─ release   GitHub-Release: Jar, Frontend-Archiv, SHA256SUMS, Statuszeilen "Abnahme: offen", "staging: …"
               └─ staging ─► deploy.yaml (environment: staging)
                               gates: Release vorhanden?                                                         (G3)
                               deploy: Vergleich mit der Version auf staging → nur geänderte Teile
                                       Rauchtest auf der Instanz → Smoke-Tests → Umgebungsprüfungen (Report als Artefakt)
                                       Ergebnis als Zeile "staging: bestanden|fehlgeschlagen – <Lauf>" im Release   (G4)

Abnahme auf staging (450-2) ─► scripts/acceptance.sh vX.Y.Z bestanden|abgelehnt <Link Testprotokoll>              (G5)

Actions → deploy → Run workflow (environment: prod, tag: vX.Y.Z) ─► deploy.yaml (environment: prod)
                               gates: staging bestanden? Abnahme bestanden?  sonst Abbruch, auch von Hand        (G4, G5)
                               ⏸ Freigabe durch Required Reviewer im Environment prod                             (G6)
                               deploy: Tag auf prod ist Vorfahre des neuen Tags? (kein vergessener Hotfix)         (G7)
                                       Vergleich mit der Version auf prod → nur geänderte Teile, dieselben Artefakte
                                       Smoke-Tests und Umgebungsprüfungen gegen prod, Zeile "prod: deployt …"       (G8)
```

| Regel | Umsetzung |
|---|---|
| Push auf `main` deployt nichts | `main.yaml` kennt kein Deployment, `release.yaml` startet nur bei Tags `v*` |
| Jeder Release landet auf staging | Job `staging` in `release.yaml` ruft `deploy.yaml` mit `environment: staging` |
| prod nur nach Gates und Freigabe | Job `gates` (G4, G5), Schutzregel des Environments `prod` (G6), Schritt G7 im Deploy-Job |
| dieselben Artefakte | `deploy-backend.sh` und `deploy-frontend.sh` laden die Dateien des GitHub-Releases, gebaut wird nur in `release.yaml` |
| Konfiguration pro Umgebung | Variablen und Secrets nur aus dem jeweiligen Environment; im Workflow steht keine Adresse |
| Änderungserkennung pro Umgebung | `scripts/detect-changes.sh` fragt `/version.txt` und `version.json` der Zielumgebung ab und vergleicht je Teil mit diesem Tag |
| keine parallelen Deployments in dieselbe Umgebung | `concurrency: deploy-<umgebung>`; staging und prod dürfen gleichzeitig |
| Testprotokoll für die freigebende Person | Zeile `Abnahme: bestanden – <Link>` im Release; die Zusammenfassung des Jobs `gates` zeigt sie neben dem Freigabe-Knopf |
| abgelehnter Release erreicht prod nicht, auch nicht von Hand | Job `gates` verlangt `Abnahme: bestanden`, auch bei `workflow_dispatch` |

Manuelles Deployment einer bestimmten Version: Actions → **deploy** → Run workflow, Umgebung (staging ist vorausgewählt),
Tag, Teile (`auto` = nur Geändertes, oder `both`, `backend`, `frontend`), bei prod für einen Rollback `rollback` ankreuzen.
Für prod gelten dabei dieselben Gates und dieselbe Freigabe.

### Freigabe Stunden oder Tage später: abgelaufene Credentials

Die Freigabe für prod kann lange nach dem Deployment auf staging kommen. Die Learner-Lab-Credentials gelten aber höchstens
vier Stunden. Unser Umgang:

1. **Gates brauchen keine AWS-Credentials.** Der Job `gates` liest nur den Release (GitHub-Token). Er läuft sofort, der
   Deploy-Job wartet danach auf die Freigabe. Ein wartender Job hält keine Credentials fest: Die Secrets werden erst
   gelesen, wenn der Job nach der Freigabe startet.
2. **Vor der Freigabe Credentials erneuern**: Lab 198911 starten, `scripts/github-set-aws-credentials.sh`. Erst dann
   freigeben. Das steht als Hinweis in der Freigabe-Checkliste unten.
3. **Vergessen?** Dann scheitert der erste Schritt "Check AWS credentials" mit einer klaren Meldung, bevor etwas deployt
   wird. prod bleibt unverändert. Credentials erneuern, dann "Re-run failed jobs". Der Re-Run liest die neuen Secrets und
   verlangt die Freigabe erneut.
4. Die Artefakte veralten nicht: Der Release liegt auf GitHub, nichts wird neu gebaut.

**Freigabe-Checkliste** (Required Reviewer): Release-Seite öffnen, Zeilen `staging: bestanden` und `Abnahme: bestanden`
prüfen, Testprotokoll lesen, Lab läuft und Credentials sind frisch, dann "Approve and deploy".

## Hotfix im Notfall: Schritt für Schritt

Ein Fehler auf prod muss sofort behoben werden, auf staging läuft ein anderer Release in der Abnahme, `main` hat
unfertige Commits. Grundlage: Szenario C in [environments.md](environments.md).

0. **Rollback prüfen**: Kam der Fehler mit dem letzten Release, und darf die Version davor laufen? Dann zuerst
   [Rollback](#rollback-auf-prod), der Fix kommt danach regulär. Sonst weiter.
1. **Welche Version läuft auf prod?**
   ```
   source scripts/env-from-tofu.sh prod && curl -s "$BACKEND_URL/version.txt"; curl -s "$FRONTEND_URL/version.json"
   ```
   Beispiel: `1.8.0`. Der Hotfix wird `v1.8.1`.
2. **Branch vom Tag auf prod**, nicht von `main`:
   ```
   git fetch --tags && git switch -c hotfix/1.8.1 v1.8.0
   ```
3. **Regressionstest zuerst**: Test schreiben, der den Fehler zeigt, und prüfen, dass er **fehlschlägt**
   (`./gradlew test`). Dann der Fix, bis der Test grün ist. Nur der Fix, nichts anderes.
4. **Pushen**: `git push -u origin hotfix/1.8.1`. Die CI läuft auf dem Branch (G1). Grün abwarten.
5. **Taggen auf dem Hotfix-Branch**: `git tag v1.8.1 && git push origin v1.8.1`. `release.yaml` akzeptiert Tags auf
   `hotfix/*`, baut, erstellt den Release (nicht als "Latest", wenn es schon eine höhere Version gibt) und deployt ihn
   **automatisch nach staging**. Die Abnahme des Releases dort ist damit unterbrochen.
6. **Auf staging prüfen**: Fehler nachstellen, er darf nicht mehr auftreten; eine Partie spielen. Ergebnis eintragen:
   `scripts/acceptance.sh v1.8.1 bestanden "<Link Testprotokoll>"`.
7. **Lab-Credentials erneuern** (falls älter als ein paar Stunden): `scripts/github-set-aws-credentials.sh`.
8. **Promotion**: Actions → deploy → Run workflow, `environment: prod`, `tag: v1.8.1`. Gates prüfen, freigeben.
   G7 lässt den Hotfix durch, weil `v1.8.0` sein Vorfahre ist. Die Änderungserkennung vergleicht mit `v1.8.0` auf prod,
   prod bekommt also nur den Fix.
9. **Fix zurück nach `main`**: PR `hotfix/1.8.1` → `develop`, dann `develop` → `main`. **Mergen**, nicht squashen oder
   cherry-picken, damit `v1.8.1` Vorfahre von `main` wird. Vergisst man das, lehnt G7 die nächste Promotion ab
   ("v1.8.1 läuft auf prod, ist aber nicht in … enthalten").
10. **staging zurück**: den Release, der vorher dort in der Abnahme war, neu deployen (Actions → deploy, `environment:
    staging`) oder gleich den nächsten Release von `main` taggen, der den Fix enthält. Ein Release ohne den Fix (z. B.
    v1.9.0) kommt wegen G7 nicht mehr nach prod; dafür gibt es `v1.9.1` (Branch `hotfix/1.9.1` ab `v1.9.0`,
    `hotfix/1.8.1` hineinmergen) oder den nächsten Release von `main`.
11. Hotfix-Branch löschen, sobald er gemergt ist.

## Rollback auf prod

Wann: Der Fehler kam mit dem letzten Release, die Version davor darf weiterlaufen, die Daten sind verträglich
(environments.md, Szenario D). Wohin: auf die letzte Version, die auf prod lief und abgenommen ist (Zeile `prod:` und
`Abnahme: bestanden` im Release, Verlauf unter Deployments → prod), nicht einfach auf "Latest".

1. Actions → deploy → Run workflow: `environment: prod`, `tag: <vorherige Version>`, `parts: auto`, **`rollback` ankreuzen**.
2. Gates: Die Zielversion muss auf staging bestanden haben und abgenommen sein. G7 prüft umgekehrt, dass sie älter ist als
   die laufende Version.
3. Freigeben. Die Änderungserkennung vergleicht mit der laufenden Version, zurückgesetzt wird nur, was sich unterscheidet.
   Das Jar liegt meist noch auf der Instanz (die letzten drei Releases), das Frontend kommt aus dem Release.
4. Smoke-Tests und Umgebungsprüfungen gegen prod. Der Release bekommt die Zeile `prod: Rollback hierher …`.
5. Danach: Fehler auf staging nachstellen und korrigieren; der nächste Release vergleicht automatisch mit der Version,
   die jetzt auf prod läuft.
