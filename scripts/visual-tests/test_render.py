"""Check renderer exit status and cleanup with a stand in test launcher."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class RendererTests(unittest.TestCase):
    def run_renderer(self, test_status, cleanup_fails, omit_stability=False, omit_variant=False):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            scripts = root / 'scripts'
            (scripts / 'visual-tests').mkdir(parents=True)
            render = scripts / 'visual-tests/render.sh'
            shutil.copyfile(Path(__file__).with_name('render.sh'), render)
            launcher = scripts / 'test.sh'
            launcher.write_text('#!/bin/bash\nif [ "$MOCK_TEST_STATUS" != 0 ]; then exit "$MOCK_TEST_STATUS"; fi\n'
                                'for t in a b; do for v in "" -light -inactive -light-inactive -narrow -light-narrow; do touch "$NN_SNAPSHOT_DIR/$t$v.png"; done; done\n'
                                'if [ "$NN_SNAPSHOT_STABILITY" = 1 ] && [ "$MOCK_OMIT_STABILITY" = 0 ]; then\n'
                                'mkdir -p "$NN_SNAPSHOT_DIR/stability"\n'
                                'for t in a b; do for v in "" -light -inactive -light-inactive -narrow -light-narrow; do touch "$NN_SNAPSHOT_DIR/stability/$t$v.png"; done; done\n'
                                'if [ "$MOCK_OMIT_VARIANT" = 1 ]; then rm "$NN_SNAPSHOT_DIR/b-narrow.png"; fi\n'
                                'fi\n')
            launcher.chmod(0o755)
            temporary = root / 'tmp'
            temporary.mkdir()
            binaries = root / 'bin'
            binaries.mkdir()
            if cleanup_fails:
                find = binaries / 'find'
                find.write_text('#!/bin/bash\nexit 1\n')
                find.chmod(0o755)
            environment = dict(os.environ, TMPDIR=str(temporary), MOCK_TEST_STATUS=str(test_status),
                               MOCK_OMIT_STABILITY=str(int(omit_stability)),
                               MOCK_OMIT_VARIANT=str(int(omit_variant)), PATH=str(binaries) + os.pathsep + os.environ['PATH'])
            result = subprocess.run(['/bin/bash', str(render), str(root / 'output')],
                                    env=environment, text=True, capture_output=True)
            self.assertEqual(result.returncode, 1 if omit_stability or omit_variant else test_status, result.stdout + result.stderr)
            self.assertEqual('warning:' in result.stderr, cleanup_fails)
            self.assertEqual(bool(list(temporary.iterdir())), cleanup_fails)

    def test_successful_capture_and_cleanup(self):
        self.run_renderer(0, False)

    def test_cleanup_failure_does_not_fail_successful_capture(self):
        self.run_renderer(0, True)

    def test_missing_stability_captures_fail_validation(self):
        self.run_renderer(0, False, omit_stability=True)

    def test_missing_variant_fails_validation(self):
        self.run_renderer(0, False, omit_variant=True)

    def test_failed_capture_is_preserved(self):
        self.run_renderer(7, False)

    def test_cleanup_failure_preserves_capture_failure(self):
        self.run_renderer(7, True)


if __name__ == '__main__':
    unittest.main()
