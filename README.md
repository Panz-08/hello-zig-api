# hello-zig-api

API HTTP sederhana yang ditulis dengan [Zig](https://ziglang.org) 0.17.1.
Mengembalikan response `hello zig` dalam format JSON.

## Endpoint

| Method | Path     | Response                              |
| ------ | -------- | ------------------------------------- |
| GET    | `/`      | `{"message":"hello zig"}`             |
| GET    | `/hello` | `{"message":"hello zig"}`             |
| GET    | `/health`| `{"status":"ok"}`                     |
| Lainnya| -        | `404 {"error":"not found"}`           |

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

curl http://localhost:8080/health
# {"status":"ok"}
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
