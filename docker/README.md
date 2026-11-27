# python_magnetgeo Docker Images

## Dockerfile-DB

Builds the `python3-magnetgeo` Debian package from this repository and ships
it, with its source package, as a local apt repository. Other projects'
images can then install `python3-magnetgeo` with apt, the same way they
install `python3-magnettools` from the `magnettools-db` image
(`my-magnettools/docker/Dockerfile-DB`).

| Stage | Content |
|-------|---------|
| `debs` | Builds the source and binary packages (`dpkg-buildpackage`) from the same sources as [`../build-deb.sh`](../build-deb.sh): `debian/` from `MAGNETGEO_REF`, the upstream tarball from the tag `v<version>`. The package build runs the test suite |
| `artifacts` | Only those files, written to disk by `docker bake artifacts` |
| `runtime` (default) | `debian:trixie` with `python3-magnetgeo` installed **from the shipped files only** (plus Debian), and a check that `python_magnetgeo` imports with the packaged version. Runs as root, so derived images can `apt-get install` |

Files in the image (and in the `artifacts` output):

```
/opt/magnetgeo/
├── MANIFEST          # package version source-package source-version
├── debs/             # python3-magnetgeo_*.deb, python-magnetgeo-doc_*.deb
│                     # + Packages/Release: a local apt repository
└── src/              # source package (.dsc, .orig.tar.gz, .debian.tar.xz)
```

Installing `python3-magnetgeo` in another image (apt takes its
dependencies, `python3-yaml` and `python3-pandas`, from Debian):

```dockerfile
FROM debian:trixie
COPY --from=registry.lncmig.local/lncmi/magnetgeo-db:<version> /opt/magnetgeo/debs/ /opt/magnetgeo/debs/
RUN echo "deb [trusted=yes] file:/opt/magnetgeo/debs ./" > /etc/apt/sources.list.d/magnetgeo.list \
 && apt-get update && apt-get install -y --no-install-recommends python3-magnetgeo
```

It can be combined with `magnettools-db` in the same image: two local
repositories, `/opt/magnettools/debs` and `/opt/magnetgeo/debs`. This was
tested on the SALOME 9.16 base image (`salome:9.16.0-trixie-devel`).

The local repository is unsigned, hence `trusted=yes`: its packages were
built in the `debs` stage of the image.

### Dependencies

- `Depends`: `python3-yaml`, `python3-pandas`.
- `Recommends`: `magnettools`, only for the `add_shape` command used by
  `Helix.create_cut` with shapes, and `python3-xlwt`, only for the CATIA
  `.xls` export. Neither is in this image (`--no-install-recommends`).
  `magnettools` is not in `magnettools-db` either, so install it from the
  LNCMI repository when `create_cut` with shapes is needed.
- Debian trixie based images only (same Debian release as the build).
- The package is `Architecture: all`.

### Sources: a git commit, never the working tree

The build context is the repository root, but
[`Dockerfile-DB.dockerignore`](Dockerfile-DB.dockerignore) sends only
`.git`. The sources are `git archive`s, so untracked files (`CLAUDE.md`,
`*.zip`, local data…) and uncommitted changes never end up in the packages:

- `debian/` comes from `MAGNETGEO_REF` (default `HEAD`, the checked out
  commit);
- the upstream tarball `python-magnetgeo_<version>.orig.tar.gz` is
  `git archive` of the tag `v<version>` (version from `debian/changelog`),
  without `debian/` and the `export-ignore` paths of `.gitattributes`,
  compressed with `gzip -n -9`: exactly the command of
  [`../build-deb.sh`](../build-deb.sh), so both give the same file. Upstream
  commits made after the tag are only packaged through `debian/patches`
  (`build-deb.sh -p`). Without the tag (a version not released yet),
  `MAGNETGEO_REF` is used for the tarball too, with a warning;
- `pyproject.toml` at that tag must have the same version.

As in `magnettools-db`, the build refuses sources that contain files
looking like credentials (`*TOKEN*`, `.claude/`, `.env*`, `*.pem`, SSH
keys…).

`build-deb.sh` builds the packages that go to the LNCMI repository (in the
cowbuilder chroot); this image is for projects that install them without
that repository.

To package uncommitted changes to `debian/`, without committing them, pass
a commit object made by `git stash create` (it does not change the branch,
the index or the stash list):

```bash
docker build -f docker/Dockerfile-DB --build-arg MAGNETGEO_REF=$(git stash create) -t magnetgeo-db .
```

`git stash create` ignores new, untracked files; `git add` them first.

### Build

From the repository root:

```bash
docker build -f docker/Dockerfile-DB -t magnetgeo-db .
docker build -f docker/Dockerfile-DB --build-arg MAGNETGEO_REF=origin/msite_to_assembly -t magnetgeo-db .
```

No secret is needed: everything comes from Debian and this repository.

| Argument | Default | Description |
|----------|---------|-------------|
| `MAGNETGEO_REF` | `HEAD` | Commit, branch or tag of this repository to package |
| `MAGNETGEO_VERSION` | *(empty)* | Debian version that `debian/changelog` of `MAGNETGEO_REF` must have, e.g. `1.0.1-9`; the build fails if it does not match. Empty: not checked |
| `BASE_OS` | `debian:trixie` | Base image of all stages |

### Build with Bake

[`docker-bake.hcl`](docker-bake.hcl) has the same targets as
`magnettools-db`. Run it from `docker/`. The build context is the parent
directory, so bake asks before reading it; in scripts, grant the access
explicitly:

```bash
cd docker
docker bake                         # magnetgeo-db: linux/amd64 + linux/arm64, pushed to registry.lncmig.local
docker bake magnetgeo-db-amd64      # one platform, loaded locally (also magnetgeo-db-arm64)
docker bake artifacts               # files only, into ../dist
docker bake --print                 # show the resolved configuration
docker bake --allow=fs.read=.. magnetgeo-db-amd64
docker bake --allow=fs.read=.. --allow=fs.write=.. artifacts
```

The packages are `Architecture: all`, so `artifacts` builds them once (on
linux/amd64). The `magnetgeo-db` images exist for both platforms so that
amd64 and arm64 project images can `COPY --from` them.

| Variable | Default | Description |
|----------|---------|-------------|
| `MAGNETGEO_REF` | `HEAD` | Commit, branch or tag to package |
| `MAGNETGEO_VERSION` | *(empty)* | Expected Debian version (checked against `debian/changelog`); also added as an image tag |
| `ARTIFACTS_DIR` | `../dist` | Output directory of the `artifacts` target |
| `BASE_OS` | `debian:trixie` | Base image |
| `REGISTRY` | `registry.lncmig.local/lncmi` | Registry prefix of the image tags |
| `TAG` | `latest` | Moving tag, always applied |

To publish the version described by `debian/changelog`:

```bash
MAGNETGEO_VERSION=$(dpkg-parsechangelog -l ../debian/changelog -S Version) docker bake
# → registry.lncmig.local/lncmi/magnetgeo-db:1.0.1-9 and :latest
```

Characters Docker tags do not allow (`~`, `+`, `:`) become `-`. The default
target pushes to the LNCMI registry, so `docker login registry.lncmig.local`
first; the per-platform targets only load the image locally. Building both
platforms needs a `docker-container` builder and arm64 emulation, see
`my-magnettools/docker/README.md`.

### Run

```bash
docker run -it --rm magnetgeo-db bash
```
