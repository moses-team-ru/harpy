# Set up a Harpy project

1. For a new application, run `harpy create <project_name>` and run
   `dart pub get` inside the generated project. For an existing application,
   inspect its manifest and entry point before making setup changes.
2. The scaffold puts application setup in `lib/main.dart` and management
   commands in `bin/<project_name>.dart`. Run the generated CLI with
   `help` to see which operations it supports for that checkout.
3. Build the application with `Harpy` and `Configuration`, then start it
   with `await app.serve()`. Keep runtime credentials in the project's
   existing environment or secret mechanism.
4. Confirm startup and the health route against a local instance. Use
   `harpy verify` for Dart analysis and tests.
