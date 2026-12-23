# hello-zig-api

API HTTP sederhana yang ditulis dengan [Zig](https://ziglang.org) 0.17.1.
Mengembalikan response `hello zig` dalam format JSON.

## Endpoint

| Method    | Path                 | Response                                            |
| --------- | -------------------- | --------------------------------------------------- |
| GET/HEAD  | `/` atau `/hello`     | `{"message":"hello zig"}`                           |
| GET/HEAD  | `/hello?name=Alpanza` | `{"message":"hello Alpanza"}` (di-decode & di-escape) |
| GET/HEAD  | `/health`             | `{"status":"ok"}`                                   |
| Non-GET/HEAD | path dikenal      | `405 {"error":"method not allowed"}` + header `allow` |
| Lainnya   | -                    | `404 {"error":"not found"}`                         |

Query string diabaikan saat mencocokkan path, jadi `/health?verbose=1` tetap
mengembalikan `{"status":"ok"}`. Parameter `name` menerima teks biasa maupun
`%XX`/`+`; encoding tidak valid dibalas `400`. Nama kosong kembali ke sapaan
bawaan, dan nama yang terlalu panjang (lebih dari 96 byte) juga dibalas `400`.
Karakter kutip, backslash, dan kontrol di-escape agar JSON tetap valid.

Server mendengarkan di `0.0.0.0:8080`.

## Prasyarat

- Zig 0.17.1

## Build & jalankan

```sh
zig build          # build binary ke zig-out/bin/hello-zig-api
zig build run      # build lalu jalankan server
zig build test     # jalankan unit test
```

Atau jalankan binary hasil build langsung:

```sh
./zig-out/bin/hello-zig-api
```

## Coba API

```sh
curl http://localhost:8080/
# {"message":"hello zig"}

curl http://localhost:8080/hello
# {"message":"hello zig"}

curl "http://localhost:8080/hello?name=Alpanza%20Pratama"
# {"message":"hello Alpanza Pratama"}

curl http://localhost:8080/health
# {"status":"ok"}

curl -i http://localhost:8080/health?verbose=1
# HTTP/1.1 200 OK ... {"status":"ok"}

curl -i -X POST http://localhost:8080/hello
# HTTP/1.1 405 Method Not Allowed
# allow: GET, HEAD
# {"error":"method not allowed"}
```

## Struktur proyek

```
.
├── build.zig
├── build.zig.zon
├── src
│   └── main.zig
└── README.md
```

## Catatan versi

Proyek ini memakai API `std.Io` baru yang diperkenalkan di Zig 0.16/0.17
(`std.Io.Threaded`, `std.Io.net.IpAddress.listen`, `std.Io.net.Server.accept`,
dan `std.http.Server` di atas `std.Io.Reader`/`std.Io.Writer`).
