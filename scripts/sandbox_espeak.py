"""Use one in-bundle eSpeak instance in each serial, isolated engine process.

Phonemizer normally copies its dylib to temporary storage for instance isolation.
BookVoiced already isolates each request in a process; relocating executable code
is unnecessary and incompatible with the sandboxed distribution.
"""
import ctypes
from pathlib import Path


def configure():
    import espeakng_loader
    from phonemizer.backend.espeak import api, wrapper

    library = Path(espeakng_loader.get_library_path()).resolve()
    data = Path(espeakng_loader.get_data_path()).resolve()

    class BundledEspeakAPI(api.EspeakAPI):
        _instance = None

        def __new__(cls, *_args, **_kwargs):
            if cls._instance is None:
                cls._instance = super().__new__(cls)
            return cls._instance

        def __init__(self, requested_library, data_path):
            if Path(requested_library).resolve() != library:
                raise RuntimeError('The frozen engine requires its bundled eSpeak library')
            if data_path is not None and Path(data_path).resolve() != data:
                raise RuntimeError('The frozen engine requires its bundled eSpeak data')
            if getattr(self, '_library', None) is not None:
                return
            loaded = ctypes.cdll.LoadLibrary(str(library))
            if loaded.espeak_Initialize(0x02, 0, str(data).encode('utf-8'), 0) <= 0:
                raise RuntimeError('Failed to initialize bundled eSpeak')
            self._library = loaded
            self._library_path = library
            # The process owns this single instance until exit. No dylib copy,
            # per-wrapper termination, or temporary executable file is needed.

    wrapper.EspeakAPI = BundledEspeakAPI
