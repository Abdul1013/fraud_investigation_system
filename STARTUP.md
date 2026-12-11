# Start the project locally

For the standalone beginner exercise that needs no supporting services, see [First HTTP endpoint](learning/http-endpoint/README.md). It runs on port 8082; the instructions below start the full backend.

Open Docker Desktop before running these commands. Run commands from the repository root.

## 1. Select Java

```bash
cd /Users/user/IT/fraud_investigation_system
export JAVA_HOME=$(/usr/libexec/java_home -v 25)
export PATH="$JAVA_HOME/bin:$PATH"
```

If Maven reports an invalid `JAVA_HOME`, rerun these exports. To keep them across new terminals, add the two export lines to `~/.zshrc`.

## 2. Configure local identity administration

In the same terminal, choose your own Keycloak administrator credentials. These commands use macOS's default zsh shell; the password prompt hides your input.

```bash
export KEYCLOAK_ADMIN_USER=local-admin
read -s 'KEYCLOAK_ADMIN_PASSWORD?Keycloak admin password: '
echo
export KEYCLOAK_ADMIN_PASSWORD
```

On subsequent starts, use your existing credentials. Bootstrap variables create the initial administrator; changing them does not reset an administrator in the persisted Keycloak volume. Do not commit credentials. Maven does not automatically load `.env` files.

## 3. Start supporting services

```bash
docker compose --profile identity --profile durable up -d
docker compose --profile identity --profile durable ps
```

This starts PostgreSQL/pgvector, Keycloak, and Temporal. Wait until Keycloak opens at <http://localhost:8081> before starting the application. To inspect service startup:

```bash
docker compose logs --tail=100 postgres keycloak temporal
```

## 4. Start the backend

In the same terminal:

```bash
mvn spring-boot:run -Dspring-boot.run.profiles=local
```

Leave this terminal running. In another terminal, check readiness:

```bash
curl http://localhost:8080/actuator/health
```

| Service | Local address |
| --- | --- |
| Application health | <http://localhost:8080/actuator/health> |
| Login learning client | <http://localhost:8080/auth/index.html> |
| Keycloak administration | <http://localhost:8081> |
| Temporal dashboard | <http://localhost:8233> |

The default setup disables AI investigation calls and uses fixture retrieval embeddings. It starts the backend without requiring local models. Protected operations require a separately provisioned Keycloak user, a verified application identity link, and the appropriate role and case grants. Keycloak administrator credentials alone do not grant application permissions. See the [Week 31 walkthrough](docs/week31-implementation.md) for identity provisioning and source-trust requirements.

Port 8081 belongs to Keycloak. Older README instructions referring to a model gateway stub on that port are historical.

## Stop and restart

Press `Ctrl+C` in the backend terminal. To stop supporting services while preserving their data:

```bash
docker compose --profile identity --profile durable stop
```

To restart, repeat steps 1–4. Do not use `down -v` unless you intend to delete the local database and identity/workflow data.

## Optional Week 32 monitoring

Start the monitoring stack:

```bash
docker compose -f observability/compose.yml up -d
```

Start the backend with monitoring enabled instead of the step 4 command:

```bash
mvn spring-boot:run -Dspring-boot.run.profiles=local,observability
```

Grafana: <http://localhost:3000>. Prometheus: <http://localhost:9090>. See the [monitoring runbook](observability/runbooks/week32-troubleshooting.md).
