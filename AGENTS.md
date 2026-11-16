# Yobo contributor conventions

- Preserve the native macOS app and its compact, top-anchored interaction model.
- Motion quality is a core requirement: transitions must remain continuous when interrupted.
- Use English documentation blocks for every declared function, method, and initializer. Include a short description, meaningful behavior or edge cases, parameters, return values, errors when applicable, and an example. Use `/** ... */` and JSDoc-style tags as requested by the project owner, including in Swift.
- Avoid incidental implementation comments. Document important constants when their purpose is not evident.
- Format commit subjects as `type (scope): description`, for example `feat (app): add the utility island`.
- Keep Dropfile non-destructive: pin or reference original files; never move or delete originals implicitly.
- Do not add a README until the project owner requests one.
- Verify with `swift test` and `./scripts/build.sh` before delivering a change.
