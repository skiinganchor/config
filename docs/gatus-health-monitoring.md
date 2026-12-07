# Gatus health monitoring

Gatus runs on Alertson and discovers enabled homelab services from each public flake `nixosConfiguration`. Service names are deduplicated across hosts; Gatus itself and services without a public URL are skipped. A service can opt out with `homelab.services.<name>.healthCheck.enable = false` without disabling the service.

## Declaring a check

Service modules with an exposed application health endpoint declare `healthCheck` using the shared option definition. The path is relative to that service's HTTPS hostname. The defaults are GET, `[STATUS] == 200`, and ignored redirects; Gatus condition expressions are Gatus-specific. A new service can declare a check like this:

```nix
healthCheck = import ../../../monitoring/health-check-option.nix {
  inherit lib;
  path = "/health";
};
```

Override settings in the service's host configuration when its verified endpoint contract requires it:

```nix
homelab.services.example.healthCheck.conditions = [
  "[STATUS] == 200"
];
homelab.services.example.healthCheck.ignoreRedirect = true;
homelab.services.example.healthCheck.enable = false;
```

The shared option helper is not a NixOS module and should be imported by service modules explicitly.

Services without this metadata remain monitored at their root URL with the legacy `[STATUS] < 500` availability condition. That check only establishes that the HTTP route responded below 500; it does not prove that the backend is healthy, and a 401, 403, or redirect can count as available. Add a dedicated check only after confirming its response and exposure behavior.

The `homelab.monitoring.healthCheckAllowFile` option supplies the Nginx include for private health routes. Its current SOPS template permits the Alertson source IP. The routes still deny all other clients and bypass authentication only on the exact health path. Keep the template and its source-IP secret on Emilia; do not broaden the allow rule to make a failed check pass.

`homelab.monitoring.resolveReverseProxyLocally` adds this machine's configured Nginx hostnames to loopback resolution. It defaults to enabled, preserving local HTTPS hostname/SNI and certificate checks while remote hostnames continue using DNS.

## Validation and troubleshooting

On a checkout, inspect generated YAML with:

```sh
nix build '.#nixosConfigurations.alertson.config.services.gatus.configFile' --no-link --print-out-paths
```

Then read the resulting `gatus.yaml` path. After deploying Alertson:

```sh
systemctl status gatus.service
journalctl -u gatus.service -b --no-pager
systemctl show gatus.service -p FragmentPath
```

Check a dedicated endpoint from Alertson using its public hostname (which should resolve to local loopback):

```sh
for endpoint in radarr/ping sonarr/ping lidarr/ping prowlarr/ping bazarr/api/system/ping navidrome/ping slskd/health aurral/api/health/live; do
  host="${endpoint%%/*}"
  path="${endpoint#*/}"
  curl -sS --connect-timeout 5 --max-time 10 -o /dev/null \
    -w '%{http_code} %{url_effective}\n' "https://${host}.tapirus.cc/${path}"
done
```

An unexpected 403 usually means the allowlist source address is wrong or the request did not originate from Alertson; verify Nginx's effective location and the SOPS-rendered include without printing its secret contents. A 3xx means the request reached an auth-protected route rather than the dedicated location; inspect the exact Nginx location and ensure authentication bypass remains limited to that route. Check `getent ahosts <service>.tapirus.cc` and `curl -v` to diagnose local DNS, TLS SNI, and certificate resolution. Inspect Gatus's dashboard and generated YAML to confirm remote Emilia and NixOS services appear. During a maintenance window, stop one backend briefly and confirm its dedicated check turns unhealthy, then restore it. From an unauthorized client, confirm the health path remains denied.
