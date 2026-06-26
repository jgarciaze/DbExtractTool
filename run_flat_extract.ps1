Set-Location "C:\DbExtractTool\Scripts"
Remove-Item "C:\DbExtractTool\TestOutput\*" -Recurse -Force -ErrorAction SilentlyContinue
.\DBobjectExtract.ps1 `
    -Instance "dev-mainagl.intermexwire.intermexwiretransfers.com" `
    -Mode E -ExtractionMethod S -ObjectTypes A -ObjectBody E `
    -Database "WireCompliance" `
    -OutputPath "C:\DbExtractTool\TestOutput" `
    -AuthMethod W -TrustCert Y *>&1 | Tee-Object -FilePath "C:\DbExtractTool\flat_extract.log"
