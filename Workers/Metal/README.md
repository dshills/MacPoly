# Metal proof worker

Run this opt-in process on a trusted private network. The worker serves one
paired coordinator and one active frame at a time. It requires Python 3 with
TLS 1.3 and a local MacPoly CLI with the distributed inspect and replay
commands. Confirm TLS support with
`python3 -c 'import ssl; print(ssl.HAS_TLSv1_3)'`. Some macOS system Python
builds lack it.

## Pair two machines

On each machine, create a different short-lived certificate and key in a
private directory. Set the common name to the device name.

```sh
umask 077
openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 7 \
  -subj "/CN=render-mini" -keyout local.key -out local.pem
openssl x509 -in local.pem -noout -fingerprint -sha256
```

Exchange **only** the public `local.pem` certificates over a trusted channel.
Save the peer's certificate as `peer.pem`. On both machines compare
`openssl x509 -in peer.pem -noout -fingerprint -sha256` against the
fingerprint shown directly on the other device. Verify the installed CLI build
on each worker and use that same identifier in its startup arguments.

```sh
python3 Workers/Metal/worker.py --id mini --build "$BUILD" \
  --cli "$MACPOLY" --cert local.pem --key local.key --peer peer.pem \
  --root "$PWD/.build/mini-scratch" --cache-mib 1024
```

By default the listener is loopback-only and prints its selected port in the
first JSON line. For a LAN run pass `--bind` with the selected local IPv4
address and optionally `--port`. The coordinator must establish TLS 1.3,
present its own certificate, trust only the worker certificate and compare
the exact DER peer certificate before uploading data. See the loopback test
in [test_worker.py](test_worker.py). Stop with Ctrl-C or SIGTERM to revoke
access. Re-pair after certificate changes.

The scratch directory is dedicated to this worker, owned by the account and
mode 0700. Active files and job cache are private to a worker session. A
new job or epoch clears the cache. An explicit purge, 120 seconds idle after
release or shutdown does the same. Retry attempts require fresh IDs. Request
status at least every five seconds. The worker abandons a lease after 30
seconds without renewal. Progress reports frame completion only. Cached
inputs and files for the current task have separate space constraints.
The cache option does not limit GPU memory.

## Film downloads

An authenticated ready status includes the original RGBA Float32 byte count,
SHA-256 and an optional `filmStream`. With that field, request `GET film` under
the same job, epoch and attempt. The reply is one fixed-length binary body.
The worker renews the lease while sending blocks of up to 512 KiB of source
pixels. There is no whole-film compression buffer.

* `rgba32f` carries the original little-endian film unchanged.
* `rgb32f-opaque` omits every fourth word only if **every** alpha word is
  exactly `00 00 80 3f`. Restore those four bytes after each 12 RGB bytes.
  No channel goes through a floating-point conversion.

If the field is absent, use the original `GET film/<offset>` in 4 MiB chunks.
New workers still support those requests. Reject unknown encodings, malformed
streams and digest mismatches. Only publish the reconstructed film after
validating its original length and digest. In the Python receipt, `returned`
counts decoded bytes and `wireBytes` counts film payload excluding headers
and TLS overhead.

## CPU-only checks

From the checkout, run `mkdir -p .build`, then
`(cd .build && python3 -B ../Workers/Metal/test_worker.py -v)`.
The tests use short-lived certificates, a loopback socket and a fake CLI.
They do not establish Metal rendering quality or performance.
Run `python3 -B Scripts/Distributed/test_transfer.py` for client validation,
legacy fallback and interrupted downloads.

## Optional system Python worker on macOS

When the worker's `/usr/bin/python3` lacks TLS 1.3, compile the adapter on
that Mac with Xcode's compiler, the system Python headers and an existing
Homebrew OpenSSL 3 installation. If needed, set `OPENSSL_PREFIX` to its
prefix. The default is `/opt/homebrew/opt/openssl@3`.

```sh
sh Workers/Metal/build-tls.sh .build/metal_tls.so
/usr/bin/python3 Workers/Metal/worker.py --tls-extension .build/metal_tls.so \
  --id mini --build "$BUILD" --cli "$MACPOLY" \
  --cert local.pem --key local.key --peer peer.pem --root "$PWD/.build/mini-scratch"
```

Supply only the adapter you built locally. The module operates directly
on accepted sockets, requires TLS 1.3 and verifies the client certificate
chain and exact pinned leaf before handing the stream to the HTTP handler.
There is no intermediate listener. The coordinator still requires Python
with native TLS 1.3.

To exercise both worker transports on a development Mac, build the module
as above and run
`(cd .build && MACPOLY_TEST_SYSTEM_TLS=metal_tls.so python3 -B ../Workers/Metal/test_worker.py -v)`.
For a full loopback replay, pass `--tls-extension .build/metal_tls.so`
to `proof.py` with its CLI, transfer driver and scene directory arguments.

## Linux RTX

Use the same certificate exchange on Linux with a [qualified portable build](../Portable/README.md).
Use a different certificate and ID for each GPU. The coordinator's pairing JSON
must include `"backend":"cudaOptix"`. Existing Metal files default to `metal`.

```sh
bin=.build/rtx/macpoly-portable
build=$(sha256sum "$bin" | cut -d' ' -f1)
python3 Workers/Metal/worker.py --backend cudaOptix --id rtx --build "$build" \
  --cli "$bin" --cert local.pem --key local.key --peer peer.pem \
  --root "$PWD/.build/rtx-scratch" --bind "$LAN_ADDRESS" --port 49501
```

The session keeps the CUDA driver initialized until shutdown. The worker checks
the executable digest and runs a real render comparison before opening a listener.
Changing the executable requires a restart and fresh review. To test the
transport privately, run the following command without a running service.

```sh
python3 Workers/Metal/proof.py "$bin" Scripts/Distributed/transfer.py Fixtures/Distributed/Chart --backend cudaOptix
```
