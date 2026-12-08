function Terraform-Init {
  [CmdletBinding()]
  param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $TFStateResourceGroupName,
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $TFStateStorageAccountName,
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $TFStateContainerName,
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $TFStateBlobName
  )

  $activity = "terraform init command execution"
  Write-Output "Starting $activity"

  terraform init -migrate-state -backend-config="resource_group_name=$TFStateResourceGroupName" `
    -backend-config="storage_account_name=$TFStateStorageAccountName" `
    -backend-config="container_name=$TFStateContainerName" `
    -backend-config="key=$TFStateBlobName"

  ThrowErrorIfCommandHadError -Activity $activity
  Write-Output "Finished $activity"
}

function ThrowErrorIfCommandHadError {
  param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $Activity
  )
  if (!$?) {
    throw "Something went wrong during: $Activity"
  }
}

function SetLocationAndOutputInformation {
  [CmdletBinding()]
  param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $Directory
  )
  Set-Location $Directory
  Write-Host "Current Directory: $( Get-Location )"

  Write-Host "Directory Content:"
  Get-ChildItem -File | ForEach-Object { Write-Host $_ }

  Write-Host "Terraform Version:"
  terraform --version
}

function Terraform-Workspace {
  [CmdletBinding()]
  param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $Workspace
  )
  $activity = "terraform Workspace '$Workspace' command execution"
  Write-Output "Starting $activity"

  $ErrorActionPreference = 'SilentlyContinue'     # new workspace command files if workspace already exist
  terraform workspace new $Workspace 2>&1 > $null # if error thrown, just means workspace exists for usage
  $ErrorActionPreference = 'Continue'             # if no workspace exists, then it will get created
  terraform workspace select $Workspace

  ThrowErrorIfCommandHadError -Activity $activity
  Write-Output "Finished $activity"
}

function Terraform-Validate {
  $activity = "terraform validation command execution"
  Write-Output "Starting $activity"

  terraform validate

  ThrowErrorIfCommandHadError -Activity $activity
  Write-Output "Finished $activity"
}

function Terraform-Plan {
  [CmdletBinding()]
  param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $TerraformOutputFileName,
    [AllowEmptyString()]
    [string] $TFVarFiles
  )

  $activity = "terraform plan command execution"
  Write-Output "Starting $activity"

  $planName = "tfplan"

  $tfVarFileArgs = GetTFVarFileArgs -TFVarFiles $TFVarFiles

  Invoke-Expression "terraform plan -out $planName $TFVarFileArgs" | Tee-Object $TerraformOutputFileName

  if ($( Test-Path $planName ) -eq $false) {
    Write-Host -ForegroundColor Red "Terraform Plan '$planName' was not created. See directory content:"
    Get-ChildItem -File | ForEach-Object { Write-Host $_ }
  }

  ThrowErrorIfCommandHadError -Activity $activity
  Write-Output "Finished $activity"
}

function Terraform-Apply {
  [CmdletBinding()]
  param (
    [AllowEmptyString()]
    [string] $TFVarFiles
  )

  $activity = "terraform apply command execution"
  Write-Output "Starting $activity"

  $tfVarFileArgs = GetTFVarFileArgs -TFVarFiles $TFVarFiles

  Invoke-Expression "terraform apply -auto-approve $TFVarFileArgs"

  ThrowErrorIfCommandHadError -Activity $activity
  Write-Output "Finished $activity"
}

function ExportRequiredTerraformOutputVariables {
  [CmdletBinding()]
  param (
    [Parameter()]
    [string] $TerraformOutputVariables
  )

  $outputVariables = GetTokens -Value $TerraformOutputVariables

  if ($outputVariables.Count -gt 0) {
    Write-Output "Exporting required variables for deployment"
    foreach ($terraformOutputVariable in $outputVariables) {
      $activity = "Exporting '$terraformOutputVariable' variable from terraform output."

      Write-Host $activity

      $output = terraform output -raw $terraformOutputVariable
      ThrowErrorIfCommandHadError -Activity $activity

      Write-Host "##vso[task.setvariable variable=$terraformOutputVariable;isoutput=true]$output"
      Write-Host "Exported."
    }
    Write-Output "Required variables exported"
  }
  else {
    Write-Host "No variables defined for export in TerraformOutputVariables parameter."
  }
}

function SetRunApplyAndNeedsManualVerification {
  [CmdletBinding()]
  param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $RunMode,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $TerraformOutputFileName
  )

  if ($( Test-Path -Path $TerraformOutputFileName ) -eq $false) {
    Write-Host -ForegroundColor Red "Terraform Output File '$TerraformOutputFileName' was not created. See directory content:"
    Get-ChildItem -File | ForEach-Object { Write-Host $_ }
  }
  else {
    $terraformOutputFile = Get-Content -Path $TerraformOutputFileName

    if( $terraformOutputFile -match "no changes" )
    {
      Write-Host "Terraform plan indicates no changes"
      Write-Host "##vso[task.setvariable variable=needsManualVerification;isoutput=true]false"
      Write-Host "##vso[task.setvariable variable=runApply;isoutput=true]false"
    }
    else {
      if ($RunMode -eq "VerifyOnDestroy") {
        $numberOfOccurancesToIndicateDeletionOfResources = 2
        $totalDestroyLines = ($terraformOutputFile |
          Select-String -Pattern "destroy" -CaseSensitive |
          Where-Object { $_ -ne "" }).length

        if ($totalDestroyLines -ge $numberOfOccurancesToIndicateDeletionOfResources) {
          Write-Host "RunMode set to VerifyOnDestroy and terraform plan indicates resources will be destroyed. Please verify..."
          Write-Host "##vso[task.setvariable variable=needsManualVerification;isoutput=true]true"
          Write-Host "##vso[task.setvariable variable=runApply;isoutput=true]true"
        }
      }
      elseif ($RunMode -eq "VerifyOnAny")
      {
        Write-Host "RunMode set to VerifyOnAny and terraform plan indicates resources will be add, removed or changed. Please verify..."
        Write-Host "##vso[task.setvariable variable=needsManualVerification;isoutput=true]true"
        Write-Host "##vso[task.setvariable variable=runApply;isoutput=true]true"
      }
      else {
        Write-Host "RunMode set to VerifyDisabled and terraform plan indicates resources will be add, removed or changed. Manual verification will be skipped..."
        Write-Host "##vso[task.setvariable variable=needsManualVerification;isoutput=true]false"
        Write-Host "##vso[task.setvariable variable=runApply;isoutput=true]true"
      }
    }
  }
}

function GetTFVarFileArgs {
  param (
    [string] $TFVarFiles
  )

  $tfVarFileArgs = ''

  foreach ($TFVarFile in (GetTokens -Value $TFVarFiles))
  {
      $tfVarFileArgs += "-var-file='$TFVarFile' "
  }

  return $tfVarFileArgs
}

# Values arrive as convertToJson output via env vars, but may still be plain space-separated text when passed as script arguments.
function GetTokens {
  param (
    [string] $Value
  )

  if ([string]::IsNullOrWhiteSpace($Value)) { return @() }

  try {
    $parsed = $Value | ConvertFrom-Json -ErrorAction Stop

    if ($parsed -is [string]) { $items = @($parsed) }
    elseif ($parsed -is [System.Collections.IEnumerable]) { $items = @($parsed | ForEach-Object { [string]$_ }) }
    else { $items = @() } # empty object default, i.e. '{}'
  }
  catch {
    $items = @($Value)
  }

  return @($items | ForEach-Object { $_ -split '\s+' } | Where-Object { $_ -ne '' })
}