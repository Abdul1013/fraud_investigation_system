# First exercise: a read-only HTTP endpoint

Branch: `learning/read-only-http-endpoint`.

This standalone Spring Boot app teaches request mapping, DTOs, JSON, status codes, and validation. Its Maven build is independent of the fraud backend. No Docker, database, Keycloak, Temporal, or AI model is needed. Java 21 or newer is required.

## Run

From the repository root on macOS:

```bash
export JAVA_HOME=$(/usr/libexec/java_home -v 25)
export PATH="$JAVA_HOME/bin:$PATH"
mvn -f learning/http-endpoint/pom.xml spring-boot:run
```

The Java command selects the Temurin 25 installation available on this machine. Select your installed JDK version if different. The app listens only on loopback, port 8082. Stop it with `Ctrl+C`.

In another terminal:

```bash
curl -i 'http://localhost:8082/learning/lesson?lesson=1'
```

Expected status: `200 OK`, content type `application/json`, and body:

```json
{"lesson":1,"topic":"Spring MVC","message":"Your first read-only endpoint works."}
```

Try invalid requests:

```bash
curl -i 'http://localhost:8082/learning/lesson?lesson=0'
curl -i 'http://localhost:8082/learning/lesson?lesson=2'
curl -i 'http://localhost:8082/learning/lesson?lesson=abc'
curl -i -X POST 'http://localhost:8082/learning/lesson'
```

The first two return `400 Bad Request` from numeric constraint validation. The third returns `400 Bad Request` because `abc` cannot be converted to an integer. POST returns `405 Method Not Allowed`. Omitting the query parameter defaults to lesson 1. Error-body details are Spring defaults, not a custom API contract.

## Follow the request

```text
GET /learning/lesson?lesson=1
  → @GetMapping selects LessonController.lesson(...)
  → @RequestParam converts the query value to int
  → @Min(1) and @Max(1) require the only implemented lesson: 1
  → controller constructs a fixed LessonResponse record
  → Jackson serializes its components into a JSON response
  → HTTP 200 OK
```

| Java/Spring element | Role |
| --- | --- |
| `@SpringBootApplication` | Starts Boot configuration and discovers components under this app's package. |
| `@RestController` | Registers the controller and makes returned objects response bodies. |
| `@GetMapping` | Maps this path to GET requests and declares JSON output. |
| `@RequestParam` | Binds a query parameter to the method argument. |
| `@Min` / `@Max` | Jakarta validation constraints enforced by Spring MVC before invoking the method. |
| `LessonResponse` | A record DTO; Jackson exposes `lesson`, `topic`, and `message` as JSON keys. |
| Returning the DTO | Produces the default success status, 200; no `ResponseEntity` is necessary here. |

Spring MVC 6.1+ supports these controller method constraints directly. This example deliberately does not add class-level `@Validated`, which would use a different validation mechanism.

## Verify

```bash
mvn -f learning/http-endpoint/pom.xml test
```

Six real HTTP tests cover default/explicit valid input, fixed DTO serialization and content type, invalid input, and unsupported POST. The test server uses a random port. This exercise does not establish production security or the readiness of the main fraud backend.

Verified on 18 November 2026: **6 tests passed, zero failures/errors/skips**, using Temurin 25. AI implemented the exercise and ran the checks; human review remains pending. [Recorded verification](verification.json) includes the command and environment limitation.

Human review exercise: predict each status code before running curl, identify the constructor call versus the controller method, and explain why returning a record produces JSON rather than a view name.
