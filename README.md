# Go Burping

A Python script for patching Go binaries, to bypass SSL cert verification and facilitate HTTPS traffic proxying and interception.

The code comes from ["How to Bypass Golang SSL Verification" by Michael Pasternak](https://unit42.paloaltonetworks.com/how-to-bypass-golang-ssl-verification/) on the CyberArk (now Palo Alto Networks) blog, and has been updated with byte signatures added for Go 1.6 through 1.27+.

## Basic Usage:

**NOTE: This will modify your file, it's recommended to make a backup or copy of it first**

Download or git clone the Python script in this repo and run it with Python 3, using `-f` to specify the Go binary to patch. Eg:

```
python goburping.py -f test-bin

 ██████╗  ██████╗     ██████╗ ██╗   ██╗██████╗ ██████╗ ██╗███╗   ██╗ ██████╗
██╔════╝ ██╔═══██╗    ██╔══██╗██║   ██║██╔══██╗██╔══██╗██║████╗  ██║██╔════╝
██║  ███╗██║   ██║    ██████╔╝██║   ██║██████╔╝██████╔╝██║██╔██╗ ██║██║  ███╗
██║   ██║██║   ██║    ██╔══██╗██║   ██║██╔══██╗██╔═══╝ ██║██║╚██╗██║██║   ██║
╚██████╔╝╚██████╔╝    ██████╔╝╚██████╔╝██║  ██║██║     ██║██║ ╚████║╚██████╔╝
 ╚═════╝  ╚═════╝     ╚═════╝  ╚═════╝ ╚═╝  ╚═╝╚═╝     ╚═╝╚═╝  ╚═══╝ ╚═════╝
                                                                           v1.2

[*] Filename: "test-bin"
[*] Go version detected: 1.23
[+] TLS "InsecureSkipVerify" check found at offset: 1852356 (0x1c43c4)
[+] TLS "InsecureSkipVerify" patched "00 00 0F 85 7E 01 00 00" -> "00 00 0F 84 7E 01 00 00"
[+] TLS "InsecureSkipVerify" check found at offset: 1887013 (0x1ccb25)
[+] TLS "InsecureSkipVerify" patched "00 00 0F 85 7E 01 00 00" -> "00 00 0F 84 7E 01 00 00"
[+] TLS "InsecureSkipVerify" check found at offset: 1888869 (0x1cd265)
[+] TLS "InsecureSkipVerify" patched "00 00 0F 85 7E 01 00 00" -> "00 00 0F 84 7E 01 00 00"
[*] Done!
```

**Before Patching:**
```
HTTPS_PROXY=http://192.168.0.100:8080 ./test-bin
2025/08/04 08:03:02 Get "https://ipinfo.io/": tls: failed to verify certificate: x509: certificate signed by unknown authority
```

**After Patching:**
```
HTTPS_PROXY=http://192.168.0.100:8080 ./test-bin
2025/08/04 08:03:25 {
  "ip": "REDACTED",
  [...]
  "readme": "https://ipinfo.io/missingauth"
}
```


Run the script with `-h` to see the other options available:
```
python goburping.py -h
usage: goburping.py [-h] [-a] [-n] [-f FILENAME] [-g] [-v VERSION] [-s] [-u]

Get a filename and patches its SSL verification check

options:
  -h, --help            show this help message and exit
  -a, --about           About this app
  -n, --nologo          Don't print the logo
  -f FILENAME, --filename FILENAME
                        File to patch
  -g, --get-version     Only print the detected Golang version
  -v VERSION, --version VERSION
                        Input version of Golang app
  -s, --singlepatch     Patch only the first occurrence
  -u, --unpatch         Attempt to undo patching and restore original bytes
```

## Adding support for a new Go version

The patch is a single-byte flip (`0F 85` → `0F 84`) in Go's `crypto/tls` certificate check, so each Go release needs its own byte signature in `supported_versions_to_bytes`. 

The `signature-finder/find.sh` script works these out automatically: for a given version it builds a vanilla and a TLS-patched Go toolchain from source, compiles the [test-app](test-app) with each, diffs the two binaries, and prints the ready-to-paste `goburping.py` line.

```
./signature-finder/find.sh 1.28
...
[*] Done. Add to supported_versions_to_bytes in goburping.py:
    "28": [[b"\x00\x00\x0f\x85\x34\x01\x00\x00", b"\x00\x00\x0f\x84\x34\x01\x00\x00"]],
```

It accepts a released version (`1.27.1`), a bare `major.minor` (`1.28`, resolved to the latest matching release tag or, for an unreleased series, the release branch), or a release candidate (`1.28rc1`). Copy the printed line into `supported_versions_to_bytes` and you're done.

It needs `git`, `gcc`, `curl`, `python3` and `binutils` on the host, or use the bundled Dockerfile for an isolated build environment:

```
docker build -t go-burp-build signature-finder
docker run --rm -v "$PWD/test-app:/test-app" -v "$PWD/out:/out" go-burp-build 1.28 /test-app /out
```
