#requires -Version 7.0
BeforeAll {
    # Charger les fonctions sans lancer l'assistant interactif.
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot 'encodeuse.v5_reviewed_v2.ps1'), [ref]$null, [ref]$errors)
    if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
    $functions = @('Get-NvencCqDecision', 'Read-NvencVmafMeasurements', 'Get-AbAv1VmafSampleStartInfo',
        'Get-AbAv1VmafSampleResultInfo', 'ConvertTo-NullableDoubleInvariant', 'Get-ObjectPropertyValue',
        'Test-NvencVmafMeasurement', 'Get-MedianDouble', 'Get-NvencSamplePath', 'Measure-NvencWeakSample')
    foreach ($node in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $functions}, $false)) {
        . ([scriptblock]::Create($node.Extent.Text))
    }
    function New-TestPoint([int]$Cq, [double]$Vmaf, [double]$Percent) {
        [pscustomobject]@{ Cq=$Cq; Vmaf=$Vmaf; Percent=$Percent; WithinSize=$Percent -le 99; ReferenceBytes=$null; EncodedBytes=$null }
    }
}

Describe 'Recherche VMAF NVENC' {
    It 'confirme le rejet puis mesure un CQ intermediaire sur la grille configuree' {
        $grid = @(20,22,24,26,28,30,32,34,36,38)
        $points = @{ 28 = New-TestPoint 28 96 190 }
        (Get-NvencCqDecision $points $grid 94).Cq | Should -Be 38
        $points[38] = New-TestPoint 38 93 85
        $next = Get-NvencCqDecision $points $grid 94
        $next.Action | Should -Be 'Measure'
        $next.Cq | Should -BeIn @(30,32,34,36)
        $points[$next.Cq] = New-TestPoint $next.Cq 94.2 98
        (Get-NvencCqDecision $points $grid 94).Action | Should -Be 'Encode'
    }

    It 'distingue le rejet confirme, la marge pour une relance et les mesures contradictoires' {
        $points = @{ 37 = New-TestPoint 37 95 105; 38 = New-TestPoint 38 93 95 }
        (Get-NvencCqDecision $points (20..38) 94).Action | Should -Be 'Size'
        (Get-NvencCqDecision @{20 = New-TestPoint 20 93 90} (20..38) 94).AllowRetry | Should -BeTrue
        (Get-NvencCqDecision @{20 = New-TestPoint 20 93 99} (20..38) 94).AllowRetry | Should -BeFalse
        $points[37] = New-TestPoint 37 93 90
        $points[38] = New-TestPoint 38 95 105
        { Get-NvencCqDecision $points (20..38) 94 } | Should -Throw '*contradictoires*'
    }

    It 'departage un pourcentage arrondi avec les octets des deux extraits' {
        $dir = Join-Path $TestDrive '.ab-av1-test'
        [void][IO.Directory]::CreateDirectory($dir)
        $source = Join-Path $TestDrive 'source.mkv'
        [IO.File]::WriteAllBytes($source,[byte[]]::new(1000))
        $row = [pscustomobject]@{ Index=1; Vmaf=94; Reference='source.mkv'; Distorted='dist.mkv' }
        $m = [pscustomobject]@{ Complete=$true; Samples=@($row); Directory=$TestDrive; Percent=99
            ReferenceBytes=$null; EncodedBytes=$null; WithinSize=$false }
        foreach ($size in @(989,990,991)) {
            [IO.File]::WriteAllBytes((Join-Path $dir 'dist.mkv'),[byte[]]::new($size))
            Test-NvencVmafMeasurement $m $source '' $TestDrive 'limite'
            $m.WithinSize | Should -Be ($size -le 990)
        }
    }

    It 'conserve la scene difficile confirmee et signale un ecart superieur a un point' {
        Mock Get-NvencSamplePath { 'sample.mkv' }
        Mock Measure-NvencWeakSample { 70.5 }
        $rows = @(foreach ($i in 1..3) {
            [pscustomobject]@{ Index=$i; Vmaf=98; Reference='ref.mkv'; Distorted='dist.mkv' }
        })
        $rows[1].Vmaf = 70
        $m = [pscustomobject]@{ Complete=$true; Samples=$rows; Directory=$TestDrive; Percent=85; CounterScore=$null }
        Test-NvencVmafMeasurement $m 'source.mkv' '' $TestDrive 'scene'
        $m.CounterScore | Should -Be 70.5
        $rows[1].Vmaf | Should -Be 70
        $rows[1].Vmaf = 68
        { Test-NvencVmafMeasurement $m 'source.mkv' '' $TestDrive 'scene' } | Should -Throw '*contre-mesure*'
    }

    It 'lit le score agrege JSON et associe les extraits meme si les lignes arrivent dans le desordre' {
        $stderr = @(
            '[ab_av1::command::sample_encode] sample 2/2 crf 29 VMAF 70.15',
            '[ab_av1::vmaf] vmaf film.sample15+60f.av1_nvenc.crf29.p7.mkv vs reference film.sample15+60f.mkv',
            '[ab_av1::command::sample_encode] encoding sample 2/2 crf 29',
            '[ab_av1::command::sample_encode] sample 1/2 crf 29 VMAF 97.24',
            '[ab_av1::vmaf] vmaf film.sample5+60f.av1_nvenc.crf29.p7.mkv vs reference film.sample5+60f.mkv'
        ) -join [Environment]::NewLine
        $json = '{"crf":29,"type":"sample-encode-done","vmaf":86.4,"predicted_encode_percent":190.2,"predicted_encode_size":10240}'
        $m = Read-NvencVmafMeasurements ([pscustomobject]@{StdOut=$json;StdErr=$stderr}) $TestDrive
        $m.Complete | Should -BeTrue
        $m.Vmaf | Should -Be 86.4
        $m.Samples[1].Reference | Should -Be 'film.sample15+60f.mkv'
        $m.Samples[1].Vmaf | Should -Be 70.15
    }
}
