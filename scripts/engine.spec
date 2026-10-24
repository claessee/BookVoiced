import os
from pathlib import Path
from PyInstaller.utils.hooks import collect_all, copy_metadata

project = Path(SPECPATH).parent
backend = Path(os.environ.get('BOOKVOICED_BACKEND_ROOT', project / '../../epub-to-m4b')).resolve()
datas, binaries, hiddenimports = [], [], []
for package in ('kokoro_onnx', 'espeakng_loader', 'phonemizer', 'onnxruntime', 'soundfile'):
    data, binary, imports = collect_all(package)
    datas += data
    binaries += binary
    hiddenimports += imports
for package in ('EbookLib', 'kokoro-onnx'):
    datas += copy_metadata(package)
a = Analysis([str(project / 'scripts/engine-entry.py')], pathex=[str(backend / 'src')],
             binaries=binaries, datas=datas, hiddenimports=hiddenimports)
pyz = PYZ(a.pure)
exe = EXE(pyz, a.scripts, [], exclude_binaries=True, name='bookvoiced-engine',
          console=True, strip=False, upx=False, target_arch='arm64')
coll = COLLECT(exe, a.binaries, a.datas, strip=False, upx=False, name='bookvoiced-engine')
app = BUNDLE(coll, name='BookVoicedEngine.app', bundle_identifier='studio.klarhet.bookvoiced.engine',
             info_plist={'LSBackgroundOnly': True, 'LSMinimumSystemVersion': '15.6'})
