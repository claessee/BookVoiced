import os
from pathlib import Path
from PyInstaller.utils.hooks import collect_all, copy_metadata

project = Path(SPECPATH).parent
backend = Path(os.environ.get('BOOKVOICED_BACKEND_ROOT', project / 'Engine')).resolve()
datas, binaries, hiddenimports = [], [], []
for package in ('espeakng_loader', 'phonemizer', 'soundfile', 'mlx'):
    data, binary, imports = collect_all(package)
    datas += data
    binaries += binary
    hiddenimports += imports
for package in ('EbookLib',):
    datas += copy_metadata(package)
# The MLX model code, phonemizer and trim are imported lazily, when the engine loads.
hiddenimports += ['epub_to_m4b.mlx_kokoro', 'epub_to_m4b.mlx_kokoro.kokoro', 'epub_to_m4b.mlx_kokoro.istftnet',
                  'epub_to_m4b.mlx_kokoro.modules', 'epub_to_m4b.mlx_kokoro.dsp', 'epub_to_m4b.mlx_kokoro.base',
                  'epub_to_m4b.mlx_kokoro.interpolate', 'epub_to_m4b.mlx_kokoro.convolution',
                  'epub_to_m4b.kokoro_text', 'epub_to_m4b.trim', 'mlx.core', 'mlx.nn']
a = Analysis([str(project / 'scripts/engine-entry.py')], pathex=[str(backend / 'src')],
             binaries=binaries, datas=datas, hiddenimports=hiddenimports)
pyz = PYZ(a.pure)
exe = EXE(pyz, a.scripts, [], exclude_binaries=True, name='bookvoiced-engine',
          console=True, strip=False, upx=False, target_arch='arm64')
coll = COLLECT(exe, a.binaries, a.datas, strip=False, upx=False, name='bookvoiced-engine')
app = BUNDLE(coll, name='BookVoicedEngine.app', bundle_identifier='studio.klarhet.bookvoiced.engine',
             info_plist={'LSBackgroundOnly': True, 'LSMinimumSystemVersion': '15.6'})
