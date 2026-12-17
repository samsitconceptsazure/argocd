# Validation record
- PASS: Bash syntax checks for every included script.
- PASS: Parsed Kubernetes YAML and checked replica counts, rolling strategy, ClusterIP boundaries, Ingress routing and encrypted storage.
- PASS: Python syntax of UI and API; local HTTP UI with mock API round-trip, version endpoint and rejection of non-allowlisted route.
- PASS: JavaScript syntax.
- NOT RUN: Image building/pushing, real FastAPI/PostgreSQL transaction integration, actual EKS or Argo CD, ALB provisioning, browser network access, cloud cleanup. These require a working Docker daemon and authorized AWS/Git environment; use LAB-TESTS.md.
