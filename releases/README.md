# Publishing the VBot chart and images

Each `office-X.Y.Z` tag records the SHA-256 checksums of the chart and both platform payloads. The release job verifies them before building the images on native Linux workers. GitHub Releases carries portable Docker archives in addition to the registry indexes. No Kubernetes context, application secret or end-user model key is required.

Use reviewed sibling checkouts of vbot-app, vbot-controld, vbot-hub and agent-core. Review local modifications before packaging. The build uses those working trees, including uncommitted application changes. A given release is identified by its checksummed inputs, not by the current default branches of the other repositories.

1. Set the same new version and appVersion in `charts/vbot/Chart.yaml`. Run `scripts/test-chart.sh` with Helm and PyYAML available.
2. Build on a machine with Docker BuildKit, the target platforms enabled, Go, Node, pnpm, Python 3 and the sibling application dependencies installed. Keep development SSO disabled.

```bash
set -eu
version=$(awk '$1=="version:" {print $2}' charts/vbot/Chart.yaml)
for arch in amd64 arm64; do
  PUBLIC_RELEASE=1 ARCH="$arch" TAG="$version-$arch" scripts/build-images.sh
  ARCH="$arch" TAG="$version-$arch" scripts/build-machine.sh
done
out=$(mktemp -d)
scripts/package-office.sh "$out"
mkdir -p "releases/$version"
cp "$out/SHA256SUMS" "releases/$version/"
```

3. Inspect the runtime archives, their third-party notices and the packaged chart. Commit the chart, workflow and matching `releases/X.Y.Z/SHA256SUMS`. Keep the binary archives out of Git.
4. Prepare a draft GitHub release for `office-X.Y.Z` on the reviewed commit. Attach the four files from the output directory. Push the corresponding Git tag and publish the draft. The tag workflow waits up to several minutes for the release assets to become available.
5. Check both platform jobs, the Docker archive checksums, the OCI chart, and both architectures of each registry index. Confirm public visibility using an anonymous pull. Do not replace inputs for a published version.

If a registry push fails after the Docker archives are uploaded, verify their checksum files against the release asset digests. Commit the verified lines to `releases/X.Y.Z/images.sha256`. The next attempt will verify, load and test those exact images without replacing the downloads.

For a test or workflow fix before publication completes, tag the fix as `office-X.Y.Z-retry.1` (increase the counter for subsequent attempts). The retry uses the original release and checks that its checksums, chart, image sources and version pins are unchanged. Leave the original tag in place. Use a new version for changes to the shipped inputs.
