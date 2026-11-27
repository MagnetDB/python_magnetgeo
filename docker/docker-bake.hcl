# Builds Dockerfile-DB: python3-magnetgeo Debian packages built from this
# repository (see README.md). Run from docker/: relative paths are resolved
# from the current directory.

# LNCMI private registry, like magnettools-db
variable "REGISTRY" {
  default = "registry.lncmig.local/lncmi"
}

variable "TAG" {
  default = "latest"
}

variable "BASE_OS" {
  default = "debian:trixie"
}

# Commit, branch or tag of this repository to package (HEAD: the checked
# out commit). For uncommitted changes, see README.md
variable "MAGNETGEO_REF" {
  default = "HEAD"
}

# Debian version that debian/changelog of MAGNETGEO_REF must have, e.g.
# 1.0.1-9 (empty: not checked). When set, the images are also tagged with it:
#   MAGNETGEO_VERSION=$(dpkg-parsechangelog -l ../debian/changelog -S Version) docker bake
variable "MAGNETGEO_VERSION" {
  default = ""
}

# Docker tags only allow [A-Za-z0-9_.-]: map Debian's ~ + : to -
function "version_tag" {
  params = [v]
  result = regex_replace(v, "[~+:]", "-")
}

function "db_tags" {
  params = [suffix]
  result = compact([
    "${REGISTRY}/magnetgeo-db:${TAG}${suffix}",
    MAGNETGEO_VERSION != "" ? "${REGISTRY}/magnetgeo-db:${version_tag(MAGNETGEO_VERSION)}${suffix}" : "",
  ])
}

# Where `docker bake artifacts` writes the .deb files and source packages
variable "ARTIFACTS_DIR" {
  default = "../dist"
}

# -------------------------
# Groups
# -------------------------

group "default" {
  targets = ["magnetgeo-db"]
}

# -------------------------
# Common target template
# -------------------------

# The context is the repository root, but only .git is sent
# (Dockerfile-DB.dockerignore)
target "_common-db" {
  context    = ".."
  dockerfile = "docker/Dockerfile-DB"
  target     = "runtime"
  args = {
    BASE_OS           = BASE_OS
    MAGNETGEO_REF     = MAGNETGEO_REF
    MAGNETGEO_VERSION = MAGNETGEO_VERSION
  }
}

# -------------------------
# Multi-platform target
# -------------------------

# The packages are "Architecture: all"; the images exist for both platforms
# so that amd64 and arm64 project images can COPY --from them.
# Pushed to REGISTRY (needs `docker login registry.lncmig.local`)
target "magnetgeo-db" {
  inherits  = ["_common-db"]
  platforms = ["linux/amd64", "linux/arm64"]
  tags      = db_tags("")
  output    = ["type=registry"]
}

# -------------------------
# Per-architecture targets (for local builds / testing): loaded into the
# local Docker image store, not pushed
# -------------------------

target "magnetgeo-db-amd64" {
  inherits  = ["_common-db"]
  platforms = ["linux/amd64"]
  tags      = db_tags("-amd64")
  output    = ["type=docker"]
}

target "magnetgeo-db-arm64" {
  inherits  = ["_common-db"]
  platforms = ["linux/arm64"]
  tags      = db_tags("-arm64")
  output    = ["type=docker"]
}

# -------------------------
# Files only: .deb files, local apt index, source packages, MANIFEST,
# written to ARTIFACTS_DIR. The packages are "Architecture: all", so one
# platform is enough.
# -------------------------

target "artifacts" {
  inherits  = ["_common-db"]
  target    = "artifacts"
  platforms = ["linux/amd64"]
  output    = ["type=local,dest=${ARTIFACTS_DIR}"]
}
