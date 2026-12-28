"""Imported first by ref/'s checks and by the tools started on their own that need numpy and the
rest: outside flake.nix's shell the script runs again, with its arguments, inside it, as the tools do
(tools/repo.sh). EGL there is software, whatever GPU the machine has."""
import os, sys, shutil, signal

if not os.environ.get('WORMHOLE_SHELL'):
    if not shutil.which('nix'):
        sys.exit('no Nix, which brings numpy and the rest (flake.nix): README, «Сборка из исходников»')
    ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
    os.execvp('nix', ['nix', '--extra-experimental-features', 'nix-command flakes', 'develop',
                      '--option', 'warn-dirty', 'false', ROOT, '--command',
                      'python3', os.path.abspath(sys.argv[0])] + sys.argv[1:])
# A stopped check ends as with Ctrl-C: its temporary folders and the processes it started go too, and
# unittest does not take it for one test's error and go on with the next.
signal.signal(signal.SIGTERM, signal.default_int_handler)
