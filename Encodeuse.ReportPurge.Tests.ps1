#requires -Version 7.0
BeforeAll {
    $script:encoderScript = Join-Path $PSScriptRoot 'encodeuse.v5_reviewed_v2.ps1'
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($script:encoderScript,[ref]$null,[ref]$errors)
    if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
    $functions = @(
        'Test-SamePath','Get-FullPathSafe','Get-ParentDirectorySafe','Assert-ReportDestinations',
        'Export-EncodeCsvReport','Export-VmafQuarantineReport','Get-ActiveAbAv1ProcessCommandLines',
        'Remove-StaleAbAv1JobDirectories','Remove-StaleLocalWorkDirectories','Test-IsSafeAbAv1JobDirectory',
        'Test-IsSubPath','Get-DirectoryLatestWriteTime','Get-DirectorySizeBestEffort','Format-FileSize',
        'Test-DirectoryReferencedByActiveMediaProcess','Test-IsSafeLocalStageDirectory','Get-LocalStageMarkerPath',
        'Test-LocalStageOwnerProcessActive','Get-ObjectPropertyValue','Remove-LocalStageDirectory','Remove-EmptyLocalWorkRoot'
    )
    foreach ($node in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $functions},$true)) {
        . ([scriptblock]::Create($node.Extent.Text))
    }
}

Describe 'Protection des rapports Encodeuse' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($root)
        $OutputReport = Join-Path $root 'bilan.csv'
        $script:VmafQuarantineReportPath = Join-Path $root 'quarantaine.csv'
        $script:ReportVideoExtensions = @('.mkv','.mp4')
        $media = Join-Path $root 'film.mkv'
        [IO.File]::WriteAllText($media,'media original')
        $script:ReportMediaPaths = @($media)
        $rows = @([pscustomobject]@{ Statut = 'Terminé' })
    }

    It 'refuse la collision avant les outils video en mode <mode>' -ForEach @(
        @{ mode = 'fichier' }, @{ mode = 'recursif' }, @{ mode = 'sous-dossiers' }
    ) {
        $season = [IO.Directory]::CreateDirectory((Join-Path $root 'entree/Saison 1')).FullName
        $episode = Join-Path $season 'episode.mkv'
        [IO.File]::WriteAllText($episode,'episode original')
        $src = if ($mode -eq 'fichier') { $episode } else { Join-Path $root 'entree' }
        $dst = Join-Path $root 'sorties'
        $params = @('-InputFile',$src,'-OutputFile',$dst,'-LocalWorkRoot',(Join-Path $root 'work'),'-FixedCrf','30')
        if ($mode -eq 'sous-dossiers') { $params += '-ProcessBySubfolder' }
        [void](New-Item -ItemType HardLink -Path $OutputReport -Target $episode)
        $pwsh = (Get-Process -Id $PID).Path
        $oldPath = $env:PATH
        try {
            # Aucun outil video accessible : le diagnostic doit provenir du precontrole.
            $env:PATH = $PSHOME
            $lines = & $pwsh -NoProfile -NonInteractive -File $script:encoderScript @params -OutputReport $OutputReport 2>&1
            $LASTEXITCODE | Should -Be 1
        } finally { $env:PATH = $oldPath }
        ($lines -join ' ') | Should -Match 'OutputReport.*designe le media'
        [IO.File]::ReadAllText($episode) | Should -Be 'episode original'
        [IO.Directory]::Exists($dst) | Should -BeFalse
    }

    It 'refuse les extensions video, une sortie prevue et deux rapports identiques' {
        $script:VmafQuarantineReportPath = Join-Path $root 'sortie.MKV'
        { Assert-ReportDestinations } | Should -Throw '*extension video*'
        $script:VmafQuarantineReportPath = Join-Path $root 'sortie.test'
        $script:ReportMediaPaths += $script:VmafQuarantineReportPath
        { Assert-ReportDestinations } | Should -Throw '*designe le media*'
        $script:VmafQuarantineReportPath = $OutputReport.ToUpperInvariant()
        { Assert-ReportDestinations } | Should -Throw '*Collision entre*'
    }

    It 'detecte deux rapports futurs via une jonction' {
        $aliasDir = Join-Path $TestDrive ('alias-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Junction -Path $aliasDir -Target $root -ErrorAction Stop)
        try {
            $OutputReport = Join-Path $root 'futur/bilan.csv'
            $script:VmafQuarantineReportPath = Join-Path $aliasDir 'futur/bilan.csv'
            { Assert-ReportDestinations } | Should -Throw '*Collision entre*'
        } finally { [IO.Directory]::Delete($aliasDir) }
    }

    It 'cree puis remplace le rapport et publie le CSV de quarantaine' {
        Export-EncodeCsvReport $OutputReport $rows
        (Import-Csv -LiteralPath $OutputReport).Statut | Should -Be 'Terminé'
        $rows[0].Statut = 'Révisé'
        Export-EncodeCsvReport $OutputReport $rows
        (Import-Csv -LiteralPath $OutputReport).Statut | Should -Be 'Révisé'
        $script:VmafQuarantineRows = $rows
        Export-VmafQuarantineReport
        (Import-Csv -LiteralPath $script:VmafQuarantineReportPath).Statut | Should -Be 'Révisé'
        @(Get-ChildItem -LiteralPath $root -Filter '*.tmp').Count | Should -Be 0
    }

    It 'conserve le CSV precedent apres une ecriture interrompue' {
        [IO.File]::WriteAllText($OutputReport,'ancien bilan')
        Mock Export-Csv -RemoveParameterType Encoding { [IO.File]::WriteAllText($LiteralPath,'partiel'); throw 'interruption simulee' }
        { Export-EncodeCsvReport $OutputReport $rows } | Should -Throw '*interruption simulee*'
        [IO.File]::ReadAllText($OutputReport) | Should -Be 'ancien bilan'
        @(Get-ChildItem -LiteralPath $root -Filter '*.tmp').Count | Should -Be 0
    }

    It 'recontrole un lien apparu juste avant le renommage' {
        Mock Export-Csv -RemoveParameterType Encoding {
            [IO.File]::WriteAllText($LiteralPath,'csv termine')
            [void](New-Item -ItemType HardLink -Path $OutputReport -Target $media)
        }
        { Export-EncodeCsvReport $OutputReport $rows } | Should -Throw '*designe le media*'
        [IO.File]::ReadAllText($media) | Should -Be 'media original'
        [IO.File]::ReadAllText($OutputReport) | Should -Be 'media original'
        @(Get-ChildItem -LiteralPath $root -Filter '*.tmp').Count | Should -Be 0
    }
}

Describe 'Purge selon la disponibilite de CIM' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($root)
        $DryRun = $false
        $script:_IsParallelChild = $false
        $job = Join-Path $root '__abav1_job_test'
        $stage = Join-Path $root 'job-test'
        function New-TestJobs {
            [void][IO.Directory]::CreateDirectory($job)
            [void][IO.Directory]::CreateDirectory($stage)
            [IO.File]::WriteAllText((Get-LocalStageMarkerPath $stage),'{"OwnerProcessId":0,"OwnerProcessStartUtcTicks":0}')
        }
        function Invoke-TestPurges {
            Remove-StaleAbAv1JobDirectories -Directory $root -MaxAgeHours 24
            Remove-StaleLocalWorkDirectories -Root $root -MaxAgeHours 24
        }
        Mock Get-DirectoryLatestWriteTime { [datetime]'2000-01-01' }
    }

    It 'evite CIM sans candidat' {
        Mock Get-CimInstance { throw 'appel inattendu' }
        Invoke-TestPurges
        Should -Invoke Get-CimInstance -Times 0 -Exactly
    }

    It 'suspend les deux purges et rend la main sur inventaire <incident>' -ForEach @(
        @{ incident = 'refuse' }, @{ incident = 'incomplet' }
    ) {
        New-TestJobs
        Mock Get-CimInstance {
            if ($incident -eq 'refuse') { throw 'acces refuse' }
            [pscustomobject]@{ Name='pwsh.exe'; ProcessId=123; CommandLine='pwsh.exe -NoProfile' }
            [pscustomobject]@{ Name='ffmpeg.exe'; ProcessId=456; CommandLine=$null }
        }
        $warnings = @(Invoke-TestPurges 3>&1)
        @($warnings | Where-Object { "$_" -match 'suspendue' }).Count | Should -Be 2
        [IO.Directory]::Exists($job) | Should -BeTrue
        [IO.Directory]::Exists($stage) | Should -BeTrue
    }

    It 'conserve les dossiers actifs et les sorties recuperables puis purge les dossiers inactifs' {
        New-TestJobs
        Mock Get-CimInstance { [pscustomobject]@{ CommandLine="ffmpeg $job $stage" } }
        Invoke-TestPurges
        [IO.Directory]::Exists($job) | Should -BeTrue
        [IO.Directory]::Exists($stage) | Should -BeTrue
        Mock Get-CimInstance {}
        $video = Join-Path $job 'encoded-video-test.mkv'
        $encoded = Join-Path $stage 'encoded.mkv'
        [IO.File]::WriteAllText($video,'video')
        [IO.File]::WriteAllText($encoded,'mux')
        Invoke-TestPurges
        [IO.File]::Exists($video) | Should -BeTrue
        [IO.File]::Exists($encoded) | Should -BeTrue
        [IO.File]::Delete($video)
        [IO.File]::Delete($encoded)
        Invoke-TestPurges
        [IO.Directory]::Exists($job) | Should -BeFalse
        [IO.Directory]::Exists($stage) | Should -BeFalse
    }
}
