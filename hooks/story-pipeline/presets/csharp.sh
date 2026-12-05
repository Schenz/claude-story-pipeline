# Preset: C# / .NET with the dotnet CLI. A starting point, not a tested recipe: tune it for your solution layout.
# Use: sp_project <name> <dir> csharp, then override any SP_<NAME>_<KEY> after it (docs/projects.md).
# Commands run inside the project dir (where the .sln or the project's .csproj files are).
sp_set CODE_REGEX '\.(cs|csproj|razor|cshtml)$'
sp_set TOOL dotnet
sp_set DEPS_DIR ""
sp_set INSTALL_CMD "dotnet restore"
# dotnet format checks whole projects; --include narrows it to the changed files.
sp_set FORMAT_CMD "dotnet format --verify-no-changes --include"
sp_set FORMAT_FIX_CMD "dotnet format --include"
# Analyzers run during the build, so the build doubles as the linter.
sp_set LINT_CMD ""
sp_set TYPECHECK_CMD "dotnet build --no-restore -warnaserror -nologo -v q"
# .NET has no "tests related to these files". Running the whole test suite is the safe default; for a big solution,
# write a wrapper that maps changed files to their test projects (docs/projects.md, "C#").
sp_set TEST_RELATED_CMD 'f() { dotnet test --no-restore -nologo; }; f'
sp_set TEST_FILE_CMD 'f() { dotnet test --no-restore -nologo --filter "FullyQualifiedName~$(basename "${1%.cs}")"; }; f'
sp_set FULL_CMD "dotnet build --no-restore -warnaserror -nologo && dotnet test --no-restore -nologo"
# Red phase is off until you add a TRX-to-contract adapter (docs/red-phase.md, ".NET"); then set RED=1,
# TEST_JSON_ARGS, and RED_REASON_REGEX to your assertion library's messages.
sp_set RED 0
sp_set RED_REASON_REGEX 'Assert\.|Expected|not implemented|NotImplementedException'
sp_guard_deny_task '(^|[[:space:]/])dotnet[[:space:]]+(add|remove)([[:space:]]+[^[:space:]]+)*[[:space:]]+(package|reference)([[:space:]]|$)'
sp_guard_deny_task '(^|[[:space:]/])dotnet[[:space:]]+(restore|new|nuget)([[:space:]]|$)'
