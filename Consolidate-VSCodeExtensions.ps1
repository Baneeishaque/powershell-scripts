#!pwsh
<#
.SYNOPSIS
    Consolidates .vscode/extensions.json files from first-level directories into a single extensions.json file.

.DESCRIPTION
    This script traverses only first-level folders in the parent directory, checks if each folder
    contains a .vscode/extensions.json file, reads and parses all found JSON files, concatenates
    all extensions while removing duplicates, and creates a new consolidated extensions.json file
    in the current folder's .vscode directory. If a first-level folder is a git repository with
    submodules, it will also check each submodule for .vscode/extensions.json files.

    The script handles the following VS Code extensions.json structure:
    - recommendations: Array of recommended extension IDs
    - unwantedRecommendations: Array of extension IDs to avoid

    Features:
    - Intelligent deduplication with priority-based conflict resolution
    - Unwanted recommendations filtering
    - Git submodule support
    - Cross-platform compatibility (Windows PowerShell 5.1+ and PowerShell Core 7+)
    - Comprehensive error handling and validation

.PARAMETER SourcePath
    The path to search for first-level directories. Defaults to parent of current directory.

.PARAMETER OutputPath
    The path where the consolidated extensions.json should be created. Defaults to current directory.

.PARAMETER Force
    Overwrite existing extensions.json file without prompting.

.PARAMETER Quiet
    Suppress non-essential output messages.

.EXAMPLE
    .\Consolidate-VSCodeExtensions.ps1
    Consolidates extensions.json files from first-level directories in the parent directory.

.EXAMPLE
    .\Consolidate-VSCodeExtensions.ps1 -SourcePath "C:\Projects" -OutputPath "C:\Projects\MyRepo"
    Consolidates extensions.json files from C:\Projects first-level directories into MyRepo.

.EXAMPLE
    .\Consolidate-VSCodeExtensions.ps1 -Force -Quiet
    Consolidates extensions with forced overwrite and minimal output.

.NOTES
    Compatible with Windows PowerShell 5.1+ and PowerShell Core 7+
    Creates .vscode directory if it doesn't exist
    Removes duplicates from arrays with intelligent priority handling
    Filters unwanted recommendations
    Uses Common-Utils.ps1 for reusable functions
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$SourcePath = (Split-Path -Parent (Get-Location).Path),

    [Parameter(Mandatory = $false)]
    [string]$OutputPath = (Get-Location).Path,

    [Parameter(Mandatory = $false)]
    [switch]$Force,

    [Parameter(Mandatory = $false)]
    [switch]$Quiet
)

# Import common utilities
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
. (Join-Path $scriptDir "Common-Utils.ps1")

# Main execution
try {
    if (-not $Quiet) {
        Write-Message "=== VS Code Extensions Consolidator ===" "Magenta"
        Write-Message "Source Path: $SourcePath" "Gray"
        Write-Message "Output Path: $OutputPath" "Gray"
        Write-Message " " "White"
    }

    # Find all extensions.json files using utility function with submodule support
    if (-not $Quiet) {
        Write-Message "Searching for .vscode/extensions.json files in first-level directories..." "Cyan"
        Write-Message "Search path: $SourcePath" "Gray"
    }

    $extensionsFiles = @()

    # Get first-level directories
    if (!(Test-Path -Path $SourcePath -PathType Container)) {
        Write-Message "Source path does not exist: $SourcePath" "Red"
        exit 1
    }

    $firstLevelDirs = Get-ChildItem -Path $SourcePath -Directory | Where-Object { !$_.Name.StartsWith('.') }

    foreach ($dir in $firstLevelDirs) {
        if (-not $Quiet) {
            Write-Message "Processing directory: $($dir.Name)" "Gray"
        }

        # Check for extensions.json in the main directory
        $extensionsJsonPath = Join-Path -Path $dir.FullName -ChildPath ".vscode/extensions.json"
        if (Test-Path -Path $extensionsJsonPath -PathType Leaf) {
            $extensionsFiles += $extensionsJsonPath
        }

        # If it's a git repository, check for submodules recursively
        if (Test-GitRepository -Path $dir.FullName) {
            if (-not $Quiet) {
                Write-Message "  → Git repository detected, checking for submodules..." "Gray"
            }

            $submodulePaths = Get-GitSubmodulePaths -RepositoryPath $dir.FullName

            if ($submodulePaths.Count -gt 0) {
                if (-not $Quiet) {
                    Write-Message "  → Found $($submodulePaths.Count) submodule(s)" "Gray"
                }

                foreach ($submodulePath in $submodulePaths) {
                    $submoduleName = Split-Path -Leaf $submodulePath
                    if (-not $Quiet) {
                        Write-Message "    → Checking submodule: $submoduleName" "Gray"
                    }

                    $submoduleExtensionsJson = Join-Path -Path $submodulePath -ChildPath ".vscode/extensions.json"
                    if (Test-Path -Path $submoduleExtensionsJson -PathType Leaf) {
                        $extensionsFiles += $submoduleExtensionsJson
                    }

                    # Recursively check submodules for their own submodules
                    $nestedSubmodulePaths = Get-GitSubmodulePaths -RepositoryPath $submodulePath
                    foreach ($nestedSubmodulePath in $nestedSubmodulePaths) {
                        $nestedSubmoduleExtensionsJson = Join-Path -Path $nestedSubmodulePath -ChildPath ".vscode/extensions.json"
                        if (Test-Path -Path $nestedSubmoduleExtensionsJson -PathType Leaf) {
                            $extensionsFiles += $nestedSubmoduleExtensionsJson
                        }
                    }
                }
            }
        }
    }

    # Display found files
    if (-not $Quiet) {
        foreach ($file in $extensionsFiles) {
            Write-Message "Found: $file" "Green"
        }
    }

    if ($extensionsFiles.Count -eq 0) {
        Write-Message "No .vscode/extensions.json files found in first-level directories." "Yellow"
        exit 0
    }

    if (-not $Quiet) {
        Write-Message "`nFound $($extensionsFiles.Count) extensions.json file(s)" "Green"
    }

    # Read all JSON files
    if (-not $Quiet) {
        Write-Message "Reading JSON files..." "Cyan"
    }
    $jsonObjects = @()
    foreach ($file in $extensionsFiles) {
        $jsonData = Read-JsonFile -FilePath $file
        if ($null -ne $jsonData) {
            $jsonObjects += $jsonData
        }
    }

    if ($jsonObjects.Count -eq 0) {
        Write-Message "No valid JSON data found in files." "Yellow"
        exit 0
    }

    # Intelligent consolidation with priority-based deduplication and unwanted recommendations filtering
    if (-not $Quiet) {
        Write-Message "Consolidating extensions..." "Cyan"
    }
    $consolidated = Merge-VSCodeExtensions -JsonObjects $jsonObjects
    if (-not $Quiet) {
        Write-Message "Consolidation complete." "Green"
    }

    # Create output file
    $vscodeDir = Join-Path -Path $OutputPath -ChildPath ".vscode"
    $outputFile = Join-Path -Path $vscodeDir -ChildPath "extensions.json"

    # Create .vscode directory if needed
    if (New-DirectoryIfNotExists -Path $vscodeDir) {
        if (-not $Quiet) {
            Write-Message "Created .vscode directory at: $vscodeDir" "Yellow"
        }
    }

    # Check if output file exists and handle overwrite protection
    if ((Test-Path -Path $outputFile -PathType Leaf) -and -not $Force) {
        Write-Message "Output file already exists: $outputFile" "Yellow"
        Write-Message "Use -Force parameter to overwrite existing file." "Gray"
        exit 0
    }

    # Write consolidated JSON file
    if (Write-JsonFile -Object $consolidated -FilePath $outputFile -SkipDeduplication $true) {
        if (-not $Quiet) {
            Write-Message "`nConsolidated extensions.json created at: $outputFile" "Green"

            # Display summary
            if ($consolidated.PSObject.Properties.Name -contains "recommendations") {
                Write-Message "Total recommendations: $($consolidated.recommendations.Count)" "Green"
            }
            if ($consolidated.PSObject.Properties.Name -contains "unwantedRecommendations") {
                Write-Message "Total unwanted recommendations: $($consolidated.unwantedRecommendations.Count)" "Green"
            }

            Write-Message "`n=== Consolidation complete! ===" "Magenta"
        }
    } else {
        Write-Message "Failed to create consolidated extensions file." "Red"
        exit 1
    }
}
catch {
    Write-Message "An error occurred: $($_.Exception.Message)" "Red"
    exit 1
}
