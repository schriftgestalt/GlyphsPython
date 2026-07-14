## Update instructions

Run the packaging script:

```sh
./package.sh            # builds the default version
./package.sh 3.14.6     # builds a specific version
```

`package.sh` contains all steps to build a python framework for Glyphs 

1. **Backup** – moves any existing `Python.framework` aside to a timestamped folder.
2. **Build** – runs `relocatable-python/make_relocatable_python_framework.py`.
3. **pip** – installs the modules we ship (`pyobjc brotli pytest certifi`).
4. **certifi post-processing** – writes `site-packages/sitecustomize.py`.
5. **Cleanup** – strips tests, Tcl/Tk, other versions, and the app scaffolding we don't need.

Configuration (Python version, macOS target, package list) lives in the `--- config ---` block at the top of the script.

> ⚠️ **Make sure to run on Apple Silicon machine to produce a universal binary. 
