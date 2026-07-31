# Prepares a Glue-friendly copy of weatherdatafinal.csv.
#
# Source columns `stations`, `conditions` and `preciptype` contain commas, which
# forces the whole file to be quoted. A quoted CSV makes the Glue crawler select
# OpenCSVSerde, which does no type inference and catalogs every column as string.
# Replacing the in-field commas removes the need for quoting, so the crawler uses
# LazySimpleSerDe and infers real types instead.
#
# Output is UTF-8 with NO byte order mark. A BOM would be read as part of the
# first column name, producing a table whose first column is named "?name".

$src = "$PSScriptRoot\weatherdatafinal.csv"
$dst = "$PSScriptRoot\weather_clean.csv"

$rows = Import-Csv $src
$cols = $rows[0].PSObject.Properties.Name

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add($cols -join ',')

foreach ($row in $rows) {
    $fields = foreach ($col in $cols) {
        $v = [string]$row.$col
        switch ($col) {
            'stations'   { $v = $v -replace ',', '|' }      # multi-valued list
            'conditions' { $v = $v -replace ',\s*', '; ' }  # "Rain, Partially cloudy"
            'preciptype' { $v = $v -replace ',\s*', '; ' }
        }
        $v -replace '"', '' -replace "`r|`n", ' '
    }
    $lines.Add($fields -join ',')
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllLines($dst, $lines, $utf8NoBom)

Write-Output "Wrote $dst"
