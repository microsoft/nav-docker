# INPUT
#     $restartingInstance (optional)
#     $bakFile (optional)
#     $appBacpac and tenantBacpac (optional)
#     $databaseCredentials (optional)
#
# OUTPUT
#     $databaseServer
#     $databaseInstance
#     $databaseName
#

if ($restartingInstance) {

    # Nothing to do

} elseif ($env:initializeEmptyDatabase -eq "Y") {

    $platformVersion = (Get-Item (Join-Path $serviceTierFolder "Microsoft.Dynamics.Nav.Server.exe")).VersionInfo
    if ($platformVersion.FileMajorPart -lt 30) {
        throw "initializeEmptyDatabase requires Business Central 30 or later."
    }
    if ($appManifest.country -isnot [string] -or $appManifest.country.Trim() -notmatch '^(W1|[A-Z]{2})$') {
        throw "initializeEmptyDatabase requires a valid country in the resolved application artifact manifest."
    }
    $applicationFamily = $appManifest.country.Trim().ToUpperInvariant()
    foreach ($name in @($databaseName, "tenant", "default")) {
        if (Test-NavDatabase -DatabaseName $name) {
            throw "initializeEmptyDatabase requires new databases; database '$name' already exists."
        }
    }

    $collation = "$env:databaseCollation".Trim()
    $collationFile = Get-MyFilePath "Collation.txt"
    if (!$collation -and (Test-Path $collationFile)) {
        $collation = "$(Get-Content $collationFile -Raw)".Trim()
    }
    if (!$collation -and ($databasePath -or $appManifest.database)) {
        if ([string]::IsNullOrWhiteSpace($databasePath) -or !(Test-Path -LiteralPath $databasePath -PathType Leaf)) {
            throw "Cannot preserve artifact collation: the downloaded database backup was not found."
        }
        $escapedBackupPath = $databasePath.Replace("'", "''")
        $backupHeaders = @(Invoke-Sqlcmd -ServerInstance "$databaseServer\$databaseInstance" `
            -Query "RESTORE HEADERONLY FROM DISK = N'$escapedBackupPath'" -QueryTimeout 30 -ErrorAction Stop)
        if ($backupHeaders.Count -ne 1 -or $backupHeaders[0].BackupType -ne 1 -or
            $backupHeaders[0].Position -ne 1 -or [string]::IsNullOrWhiteSpace($backupHeaders[0].Collation)) {
            throw "Cannot preserve artifact collation: expected one full database backup with a collation."
        }
        $collation = $backupHeaders[0].Collation.Trim()
        Write-Host "Using artifact database collation: $collation"
    }
    if (!$collation) {
        $collation = "Latin1_General_100_CS_AS"
    }
    Write-Host "Creating platform-only application database for $applicationFamily"
    New-NAVApplicationDatabase -DatabaseServer "$databaseServer\$databaseInstance" -DatabaseName "tenant" -Collation $collation -ErrorAction Stop | Out-Null

    # Initialize tenant system tables before using the existing multitenant split.
    Set-NAVServerConfiguration -ServerInstance $ServerInstance -KeyName "DatabaseName" -KeyValue "tenant" -WarningAction SilentlyContinue
    Set-NAVServerConfiguration -ServerInstance $ServerInstance -KeyName "Multitenant" -KeyValue "false" -WarningAction SilentlyContinue
    Set-NAVServerConfiguration -ServerInstance $ServerInstance -KeyName "UsePermissionSetsFromExtensions" -KeyValue "false" -WarningAction SilentlyContinue
    Start-Service -Name $NavServiceName -WarningAction Ignore
    Set-NAVApplication -ServerInstance $ServerInstance -ApplicationFamily $applicationFamily -Force -ErrorAction Stop
    Sync-NAVTenant -ServerInstance $ServerInstance -Force
    Stop-Service -Name $NavServiceName -WarningAction Ignore
    Invoke-Sqlcmd -ServerInstance "$databaseServer\$databaseInstance" -Database "tenant" -ErrorAction Stop -Query 'CREATE USER [NT AUTHORITY\SYSTEM] FOR LOGIN [NT AUTHORITY\SYSTEM];'
    Export-NAVApplication -DatabaseServer $databaseServer -DatabaseInstance $databaseInstance -DatabaseName "tenant" -DestinationDatabaseName $databaseName -Force -ServiceAccount 'NT AUTHORITY\SYSTEM' | Out-Null
    Remove-NAVApplication -DatabaseServer $databaseServer -DatabaseInstance $databaseInstance -DatabaseName "tenant" -Force | Out-Null

    if (!$licenseFile -and $licenseFilePath) {
        $licenseFile = $licenseFilePath
    }

} elseif ($bakfile -ne "") {

    # .bak file specified - restore and use
    # if bakfile specified, download, restore and use
    
    if ($bakfile.StartsWith("https://") -or $bakfile.StartsWith("http://"))
    {
        $bakfileurl = $bakfile
        $databaseFile = (Join-Path $runPath "mydatabase.bak")
        Write-Host "Downloading database backup file '$bakfileurl'"
        if ($bakfileurl -like "http://*") {
            Write-Host "WARNING: Downloading database backups over HTTP is insecure. Use HTTPS instead." -ForegroundColor Yellow
        }
        (New-Object System.Net.WebClient).DownloadFile($bakfileurl, $databaseFile)
    
    } else {

        Write-Host "Using Database .bak file '$bakfile'"
        if (!(Test-Path -Path $bakfile -PathType Leaf)) {
        	Write-Error "ERROR: Database Backup File not found."
            Write-Error "The file must be uploaded to the container or available on a share."
            exit 1
        }
        $databaseFile = $bakFile
    }

    # Restore database
    $databaseFolder = "c:\databases\my"
    
    if (!(Test-Path -Path $databaseFolder -PathType Container)) {
        New-Item -Path $databaseFolder -itemtype Directory | Out-Null
    }

    $databaseServerInstance = $databaseServer
    if ("$databaseInstance" -ne "") {
        $databaseServerInstance += "\$databaseInstance"
    }
    Write-Host "Using database server $databaseServerInstance"

    if (!$multitenant) {
        New-NAVDatabase -DatabaseServer $databaseServer `
                        -DatabaseInstance $databaseInstance `
                        -DatabaseName "$databaseName" `
                        -FilePath "$databaseFile" `
                        -DestinationPath "$databaseFolder" `
                        -Timeout $SqlTimeout | Out-Null

        Set-DatabaseCompatibilityLevel -DatabaseServer $databaseServer -DatabaseInstance $databaseInstance -DatabaseName $databaseName

        if ($roleTailoredClientFolder -and (Test-Path "$roleTailoredClientFolder\finsql.exe")) {
            Start-Process -FilePath "$roleTailoredClientFolder\finsql.exe" -ArgumentList "Command=upgradedatabase, Database=$databaseName, ServerName=$databaseServerInstance, ntauthentication=1, logFile=c:\run\errorlog.txt" -Wait
        }
        else {
            Invoke-NAVApplicationDatabaseConversion -databaseServer $databaseServerInstance -databaseName $databaseName -Force | Out-Null
        }
    } else {
        New-NAVDatabase -DatabaseServer $databaseServer `
                        -DatabaseInstance $databaseInstance `
                        -DatabaseName "tenant" `
                        -FilePath "$databaseFile" `
                        -DestinationPath "$databaseFolder" `
                        -Timeout $SqlTimeout | Out-Null
    
        Set-DatabaseCompatibilityLevel -DatabaseServer $databaseServer -DatabaseInstance $databaseInstance -DatabaseName "tenant"

        if ($roleTailoredClientFolder -and (Test-Path "$roleTailoredClientFolder\finsql.exe")) {
            Start-Process -FilePath "$roleTailoredClientFolder\finsql.exe" -ArgumentList "Command=upgradedatabase, Database=$databaseName, ServerName=$databaseServerInstance, ntauthentication=1, logFile=c:\run\errorlog.txt" -Wait
        }
        else {
            Invoke-NAVApplicationDatabaseConversion -databaseServer $databaseServerInstance -databaseName "tenant" -force | Out-Null
        }

        Write-Host "Exporting Application to $DatabaseName"
        Invoke-sqlcmd -serverinstance $databaseServerInstance -Database "tenant" -query 'CREATE USER "NT AUTHORITY\SYSTEM" FOR LOGIN "NT AUTHORITY\SYSTEM";'
        Export-NAVApplication -DatabaseServer $DatabaseServer -DatabaseInstance $DatabaseInstance -DatabaseName "tenant" -DestinationDatabaseName $databaseName -Force -ServiceAccount 'NT AUTHORITY\SYSTEM' | Out-Null
        Write-Host "Removing Application from tenant"
        Remove-NAVApplication -DatabaseServer $DatabaseServer -DatabaseInstance $DatabaseInstance -DatabaseName "tenant" -Force | Out-Null
    }

} elseif ("$appBacpac" -ne "") {

    # appBacpac and tenantBacpac specified - restore and use

    if (Test-NavDatabase -DatabaseName "tenant") {
        Remove-NavDatabase -DatabaseName "tenant"
    }
    if (Test-NavDatabase -DatabaseName "default") {
        Remove-NavDatabase -DatabaseName "default"
    }
    
    $dbName = "app"
    $appBacpac, $tenantBacpac | % {
        if ($_) {
            if ($_.StartsWith("https://") -or $_.StartsWith("http://"))
            {
                $databaseFile = (Join-Path $runPath "${dbName}.bacpac")
                Write-Host "Downloading ${dbName}.bacpac"
                if ($_ -like "http://*") {
                    Write-Host "WARNING: Downloading BACPACs over HTTP is insecure. Use HTTPS instead." -ForegroundColor Yellow
                }
                (New-Object System.Net.WebClient).DownloadFile($_, $databaseFile)
            } else {
                if (!(Test-Path -Path $_ -PathType Leaf)) {
            	    Write-Error "ERROR: Database Backup File not found."
                    Write-Error "The file must be uploaded to the container or available on a share."
                    exit 1
                }
                $databaseFile = $_
            }
            Restore-BacpacWithRetry -Bacpac $databaseFile -DatabaseName $dbName
        }
        $dbName = "tenant"
    }

    $databaseServer = "localhost"
    $databaseInstance = "SQLEXPRESS"
    $databaseName = "app"

    if ("$licenseFile" -eq "") {
        if (Test-Path (Join-Path $serviceTierFolder "Cronus.flf")) {
            $licenseFile = Join-Path $serviceTierFolder "Cronus.flf"
        } else {
            $licenseFile = Join-Path $serviceTierFolder "Cronus.bclicense"
        }
    }

} elseif ($databaseCredentials) {

    if (Test-Path $myPath -PathType Container) {
        $EncryptionKeyFile = Join-Path $myPath 'DynamicsNAV.key'
    } else {
        $EncryptionKeyFile = Join-Path $runPath 'DynamicsNAV.key'
    }
    if (!(Test-Path $EncryptionKeyFile -PathType Leaf)) {
        New-NAVEncryptionKey -KeyPath $EncryptionKeyFile -Password $EncryptionSecurePassword -Force | Out-Null
    }

    Set-NAVServerConfiguration -ServerInstance $ServerInstance -KeyName "EnableSqlConnectionEncryption" -KeyValue "true" -WarningAction SilentlyContinue
    Set-NAVServerConfiguration -ServerInstance $ServerInstance -KeyName "TrustSQLServerCertificate" -KeyValue "true" -WarningAction SilentlyContinue

    $databaseServerInstance = $databaseServer
    if ("$databaseInstance" -ne "") {
        $databaseServerInstance += "\$databaseInstance"
    }
    Write-Host "Import Encryption Key"
    Import-NAVEncryptionKey -ServerInstance $ServerInstance `
                            -ApplicationDatabaseServer $databaseServerInstance `
                            -ApplicationDatabaseCredentials $DatabaseCredentials `
                            -ApplicationDatabaseName $DatabaseName `
                            -KeyPath $EncryptionKeyFile `
                            -Password $EncryptionSecurePassword `
                            -WarningAction SilentlyContinue `
                            -Force
    
    Set-NavServerConfiguration -serverinstance $ServerInstance -databaseCredentials $DatabaseCredentials -WarningAction SilentlyContinue

} elseif ($databaseServer -eq "localhost" -and $databaseInstance -eq "SQLEXPRESS" -and $multitenant) {

    if (!(Test-NavDatabase -DatabaseName "tenant")) {
        Copy-NavDatabase -SourceDatabaseName $databaseName -DestinationDatabaseName "tenant"
        Remove-NavDatabase -DatabaseName $databaseName
        Write-Host "Exporting Application to $DatabaseName"
        Invoke-sqlcmd -serverinstance "$DatabaseServer\$DatabaseInstance" -Database tenant -query 'CREATE USER "NT AUTHORITY\SYSTEM" FOR LOGIN "NT AUTHORITY\SYSTEM";'
        Export-NAVApplication -DatabaseServer $DatabaseServer -DatabaseInstance $DatabaseInstance -DatabaseName "tenant" -DestinationDatabaseName $databaseName -Force -ServiceAccount 'NT AUTHORITY\SYSTEM' | Out-Null
        Write-Host "Removing Application from tenant"
        Remove-NAVApplication -DatabaseServer $DatabaseServer -DatabaseInstance $DatabaseInstance -DatabaseName "tenant" -Force | Out-Null
    }
}

