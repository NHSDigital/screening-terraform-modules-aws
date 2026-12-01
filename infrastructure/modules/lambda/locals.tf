locals {
  # Use the caller-supplied secret name if provided; otherwise fall back
  # to the auto-generated context ID. The caller controls the generated
  # name by setting context labels: service, environment, stack, name, etc.
  function_name = var.function_name != null ? var.function_name : module.this.id

  source_dir = var.source_path != null ? var.source_path : "../../lambdas/${var.handler_prefix}/"

  # Compiled wheels (e.g. grpcio, protobuf) must match the Lambda runtime, not the build host.
  pip_platforms = {
    arm64  = "manylinux2014_aarch64"
    x86_64 = "manylinux2014_x86_64"
  }
  bundle_architecture = try(var.architectures[0], "x86_64")

  # Builds in a temporary directory so the source tree is never polluted; the shell step leaves
  # the working directory there and ":zip" packages it.
  bundle_script = var.bundle_files == null ? "" : <<-EOT
    set -eu
    build_dir="$(mktemp -d)"
    cp ${join(" ", var.bundle_files)} "$build_dir/"
    python3 -m pip install --quiet --disable-pip-version-check --no-compile --only-binary=:all: --implementation cp --platform ${local.pip_platforms[local.bundle_architecture]} --python-version ${trimprefix(var.python_version, "python")} --target "$build_dir" --requirement requirements.txt
    cd "$build_dir"
  EOT

  bundle_commands = [local.bundle_script, ":zip"]

  # The upstream module takes a string or a list of objects; jsondecode keeps both branches strings
  # so a plain source_path stays exactly what it was before this input existed.
  source_path = jsondecode(
    var.bundle_files == null
    ? jsonencode(local.source_dir)
    : jsonencode([{ path = local.source_dir, commands = local.bundle_commands }])
  )
}
