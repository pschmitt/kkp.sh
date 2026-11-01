# Agent instructions

`kkp.sh` is a shell utility for working with Kubermatic Kubernetes Platform installations, with a container packaging option. Treat authentication material and cluster details as sensitive; use placeholders in examples and never include private endpoints or credentials in shared documentation.

## Working and validation

- Read the README and relevant script before changing command-line behavior.
- Use shell syntax and lint checks where available; do not run commands against a live cluster as validation.
- Before changing GitHub Actions, check whether [pschmitt/ci-workflows](https://github.com/pschmitt/ci-workflows) provides a reusable workflow or action. Preserve current behavior and check coverage, and use `@main` for shared workflow or action references.
