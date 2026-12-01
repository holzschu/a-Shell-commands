// Opt-in startup for WASI commands with a three-argument main. wasi-libc's
// weak __main_void loads argv and calls __main_argc_argv; keep that startup.
extern char **environ;
extern int main(int, char **, char **);

int __main_argc_argv(int argc, char **argv) {
    return main(argc, argv, environ);
}
