# Microsoft Dynamics NAV in Docker

This GitHub repository aims to provide a centralized location for community engagement. In here you will find documentation, Dockerfiles and additional developer resources. 

Dynamics NAV in Docker is based on a generic image, which can run any version of NAV (NAV 2016 and up).
Specific images with a specific version of NAV can be built using the generic image and a NAV DVD.

Visit the [Microsoft Docker Hub](https://hub.docker.com/r/microsoft/dynamics-nav/) for information about specific images

## Empty database initialization (BC30+)

Set `initializeEmptyDatabase=Y`, `multitenant=Y` and `IsBcSandbox=N` when starting a generic
container from BC30+ artifacts. With BcContainerHelper, use `-multitenant`,
`-runSandboxAsOnPrem` and `-additionalParameters @('--env initializeEmptyDatabase=Y')`.
This opt-in initializes a new local application database with platform/System
symbols and an empty default tenant instead of restoring the artifact database.
The application family is initialized from the resolved application artifact's
country (uppercased, including `W1`), not the locale or platform override.
No bundled AL applications or companies are installed. Normal startup is unchanged
without the flag.

Database initialization and platform-artifact selection are independent.
`platformArtifactUrl` only selects the runtime artifacts; it never enables empty
database initialization. Set `initializeEmptyDatabase=Y` with either normal platform
resolution or an explicit `platformArtifactUrl` override.

The existing license and user setup is retained; supply an appropriate license
for the applications you intend to install. For empty database initialization,
set `databaseCollation` (for example `--env databaseCollation=French_100_CI_AS`)
to override `Collation.txt` (`C:\run\my` before `C:\run`). Values are trimmed.
If neither supplies a value, startup reads the downloaded application database
backup's header to preserve its collation, without restoring it. A referenced but
missing backup or an invalid/ambiguous header fails initialization. The existing
`Latin1_General_100_CS_AS` fallback applies only when no backup is referenced.
Invalid explicit collations fail database initialization. Normal restores are unaffected.

Startup uses database-backed permission sets (`UsePermissionSetsFromExtensions=false`)
for the initial SUPER user. Consumers must install their foundation/permission-bearing
applications, enable `UsePermissionSetsFromExtensions=true` and restart the container,
then create and initialize their company before installing remaining applications
that require per-company setup. The image does not create companies or demo data,
install application packages, or exclude tests on the consumer's behalf.
Normal container restarts preserve the databases and tenant data.

This mode requires fresh local SQL databases and does not support database
backups/overrides, DVD installs, files-only/image-build mode or automatic test
toolkit installation. Existing databases are never replaced.

## Issues

For any issues, please file under this GitHub project on the [Issues section](https://github.com/Microsoft/nav-docker/issues).

## Troubleshooting & Frequently Asked Questions

- Licensing for Microsoft Dynamics NAV: Regardless of where you run it - VM, Docker, physical, cloud, on prem - the licensing model is the same.

## License

The Docker resource files for Microsoft Dynamics NAV are licensed under the MIT license.  See the [LICENSE file](LICENSE) for more details.

## Contributing

This project has adopted the [Microsoft Open Source Code of Conduct](https://opensource.microsoft.com/codeofconduct/). For more information see the [Code of Conduct FAQ](https://opensource.microsoft.com/codeofconduct/faq/) or contact [opencode@microsoft.com](mailto:opencode@microsoft.com) with any additional questions or comments.
