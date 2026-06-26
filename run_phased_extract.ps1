Set-Location "C:\DbExtractTool\Scripts"
Remove-Item "C:\DbExtractTool\TestOutputPhased\*" -Recurse -Force -ErrorAction SilentlyContinue
.\DBobjectExtract.ps1 `
    -Instance "dev-mainagl.intermexwire.intermexwiretransfers.com" `
    -Mode E -ExtractionMethod D -ObjectTypes A -ObjectBody E `
    -OutputPath "C:\DbExtractTool\TestOutputPhased" `
    -AuthMethod W -TrustCert Y
