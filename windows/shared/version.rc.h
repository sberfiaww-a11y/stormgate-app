// Сведения о файле для обеих программ. До подключения задайте APP_FILE и APP_ABOUT.
// По CompanyName и ProductName приложение находит свою папку данных: %APPDATA%\StormGate\StormGate.
#if defined(FLUTTER_VERSION_MAJOR) && defined(FLUTTER_VERSION_MINOR) && defined(FLUTTER_VERSION_PATCH) && defined(FLUTTER_VERSION_BUILD)
#define APP_NUMBER FLUTTER_VERSION_MAJOR,FLUTTER_VERSION_MINOR,FLUTTER_VERSION_PATCH,FLUTTER_VERSION_BUILD
#else
#define APP_NUMBER 1,0,0,0
#endif
#if defined(FLUTTER_VERSION)
#define APP_TEXT FLUTTER_VERSION
#else
#define APP_TEXT "1.0.0"
#endif

VS_VERSION_INFO VERSIONINFO
 FILEVERSION APP_NUMBER
 PRODUCTVERSION APP_NUMBER
 FILEFLAGSMASK VS_FFI_FILEFLAGSMASK
 FILEOS VOS__WINDOWS32
 FILETYPE VFT_APP
BEGIN
    BLOCK "StringFileInfo"
    BEGIN
        BLOCK "040904e4"
        BEGIN
            VALUE "CompanyName", "StormGate"
            VALUE "FileDescription", APP_ABOUT
            VALUE "FileVersion", APP_TEXT
            VALUE "InternalName", APP_FILE
            VALUE "OriginalFilename", APP_FILE
            VALUE "ProductName", "StormGate"
            VALUE "ProductVersion", APP_TEXT
        END
    END
    BLOCK "VarFileInfo"
    BEGIN
        VALUE "Translation", 0x409, 1252
    END
END
