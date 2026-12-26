using System.Management.Automation;

namespace WindowsCliPredictor;

internal sealed class RobocopyCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Switches =
    [
        new("/S", "Copy subdirectories, excluding empty ones", false),
        new("/E", "Copy subdirectories, including empty ones", false),
        new("/LEV:", "Only copy the top N levels of the source directory tree", false),
        new("/Z", "Copy files in restartable mode", false),
        new("/B", "Copy files in backup mode", false),
        new("/ZB", "Use restartable mode; if access denied use backup mode", false),
        new("/J", "Copy using unbuffered I/O (recommended for large files)", false),
        new("/EFSRAW", "Copy all encrypted files in EFS RAW mode", false),
        new("/COPY:", "Specify file properties to copy (D,A,T,S,O,U)", false),
        new("/DCOPY:", "Specify directory properties to copy (D,A,T,E,X)", false),
        new("/SEC", "Copy files with security (equivalent to /COPY:DATS)", false),
        new("/COPYALL", "Copy ALL file info (equivalent to /COPY:DATSOU)", false),
        new("/NOCOPY", "Copy NO file info", false),
        new("/PURGE", "Delete dest files/dirs that no longer exist in source", false),
        new("/MIR", "Mirror a directory tree (equivalent to /E plus /PURGE)", false),
        new("/MOV", "Move files (delete from source after copying)", false),
        new("/MOVE", "Move files and dirs (delete from source after copying)", false),
        new("/MT", "Do multi-threaded copies (default 8 threads)", false),
        new("/MT:", "Do multi-threaded copies with N threads (1-128)", false),
        new("/CREATE", "Create directory tree and zero-length files only", false),
        new("/FAT", "Create destination files using 8.3 FAT file names only", false),
        new("/256", "Turn off very long path (> 256 characters) support", false),
        new("/SL", "Copy symbolic links versus the target", false),
        new("/SJ", "Copy junctions versus the junction target", false),
        new("/A", "Copy only files with the Archive attribute set", false),
        new("/M", "Copy only files with the Archive attribute and reset it", false),
        new("/IA:", "Include only files with any of the given attributes set", false),
        new("/XA:", "Exclude files with any of the given attributes set", false),
        new("/XF", "Exclude files matching given names/paths/wildcards", false),
        new("/XD", "Exclude directories matching given names/paths", false),
        new("/XC", "Exclude changed files", false),
        new("/XN", "Exclude newer files", false),
        new("/XO", "Exclude older files", false),
        new("/XX", "Exclude extra files and directories", false),
        new("/XL", "Exclude lonely files and directories", false),
        new("/IS", "Include same files", false),
        new("/IT", "Include tweaked files", false),
        new("/MAX:", "Maximum file size in bytes", false),
        new("/MIN:", "Minimum file size in bytes", false),
        new("/MAXAGE:", "Maximum file age (exclude older than N days/date)", false),
        new("/MINAGE:", "Minimum file age (exclude newer than N days/date)", false),
        new("/MAXLAD:", "Maximum last access date", false),
        new("/MINLAD:", "Minimum last access date", false),
        new("/XJ", "Exclude junction points and symbolic links", false),
        new("/XJD", "Exclude junction points and symbolic links for directories", false),
        new("/XJF", "Exclude symbolic links for files", false),
        new("/R:", "Number of retries on failed copies (default 1 million)", false),
        new("/W:", "Wait time between retries in seconds (default 30)", false),
        new("/REG", "Save /R:n and /W:n in the Registry as default settings", false),
        new("/TBD", "Wait for sharenames to be defined", false),
        new("/L", "List only (preview) — don't copy, timestamp, or delete any files", false),
        new("/X", "Report all extra files, not just those selected", false),
        new("/V", "Produce verbose output showing skipped files", false),
        new("/TS", "Include source file timestamps in the output", false),
        new("/FP", "Include full pathname of files in the output", false),
        new("/BYTES", "Print sizes as bytes", false),
        new("/NS", "No size — don't log file sizes", false),
        new("/NC", "No class — don't log file classes", false),
        new("/NFL", "No file list — don't log file names", false),
        new("/NDL", "No directory list — don't log directory names", false),
        new("/NP", "No progress — don't display percentage copied", false),
        new("/ETA", "Show estimated time of arrival of copied files", false),
        new("/LOG:", "Output status to LOG file (overwrite existing log)", false),
        new("/LOG+:", "Output status to LOG file (append to existing log)", false),
        new("/UNILOG:", "Output status to LOG file as UNICODE (overwrite)", false),
        new("/UNILOG+:", "Output status to LOG file as UNICODE (append)", false),
        new("/TEE", "Output to console window as well as the log file", false),
        new("/NJH", "No job header", false),
        new("/NJS", "No job summary", false),
        new("/UNICODE", "Output status as UNICODE", false)
    ];

    private static readonly string[] CopyFlags = ["DAT", "DATS", "DATSO", "DATSOU", "D", "A", "T", "S", "O", "U"];
    private static readonly string[] DirCopyFlags = ["DA", "DAT", "D", "A", "T", "E", "X"];

    public IReadOnlyList<string> CommandNames => ["robocopy", "robocopy.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        if (context.ActiveToken.StartsWith("/COPY:", StringComparison.OrdinalIgnoreCase))
        {
            var filter = context.ActiveToken["/COPY:".Length..];
            return CliFormatting.FilterAndRank(CopyFlags, f => f, filter, allowSubstring: !context.IsTabCompletion)
                .Select(f => new CliCandidate($"/COPY:{f}", f, $"Copy file flags ({f})", AlreadyFormatted: true))
                .ToList();
        }

        if (context.ActiveToken.StartsWith("/DCOPY:", StringComparison.OrdinalIgnoreCase))
        {
            var filter = context.ActiveToken["/DCOPY:".Length..];
            return CliFormatting.FilterAndRank(DirCopyFlags, f => f, filter, allowSubstring: !context.IsTabCompletion)
                .Select(f => new CliCandidate($"/DCOPY:{f}", f, $"Copy directory flags ({f})", AlreadyFormatted: true))
                .ToList();
        }

        if (context.ActiveToken.StartsWith("/", StringComparison.Ordinal))
        {
            return CliFormatting.CompleteFlags(Switches, context.ActiveToken, context.IsTabCompletion);
        }

        var positionalCount = context.PrecedingTokens.Count(t => !t.Value.StartsWith("/", StringComparison.Ordinal));
        if (positionalCount < 2)
        {
            if (!context.IsTabCompletion)
            {
                return [];
            }

            // Strip trailing backslashes on directory paths to avoid robocopy's trailing-backslash quoting trap.
            var dirs = CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory, directoriesOnly: true);
            return dirs.Select(d =>
            {
                var trimmed = d.CompletionText.TrimEnd('\\', '/');
                if (trimmed.Length == 2 && trimmed[1] == ':')
                {
                    trimmed = d.CompletionText;
                }

                return d with { CompletionText = trimmed };
            }).ToList();
        }

        if (context.IsTabCompletion || string.IsNullOrEmpty(context.ActiveToken))
        {
            return CliFormatting.CompleteFlags(Switches, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}

internal sealed class IcaclsCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Switches =
    [
        new("/grant", "Grant specified user access rights (adds to existing explicit permissions)", true),
        new("/grant:r", "Grant specified user access rights (replaces existing explicit permissions)", true),
        new("/deny", "Explicitly deny specified user access rights", true),
        new("/remove", "Remove all occurrences of SID in the ACL", true),
        new("/remove:g", "Remove all occurrences of granted rights for SID", true),
        new("/remove:d", "Remove all occurrences of denied rights for SID", true),
        new("/setowner", "Change owner of all matching names", true),
        new("/setintegritylevel", "Explicitly add an integrity ACE to matching files", true),
        new("/inheritance:e", "Enable inheritance", false),
        new("/inheritance:d", "Disable inheritance and copy inherited ACEs", false),
        new("/inheritance:r", "Disable inheritance and remove all inherited ACEs", false),
        new("/save", "Store DACLs for matching files/folders into an ACL file", true),
        new("/restore", "Apply stored DACLs from an ACL file to files in directory", true),
        new("/verify", "Find all files whose ACLs are not in canonical form", false),
        new("/reset", "Replace ACLs with default inherited ACLs", false),
        new("/substitute", "Replace an existing SID with a new SID", true),
        new("/findsid", "Find all matching names that contain an ACL mentioning SID", true),
        new("/T", "Perform the operation on all matching files/directories recursively", false),
        new("/C", "Continue on file errors", false),
        new("/L", "Perform the operation on a symbolic link itself versus its target", false),
        new("/Q", "Suppress success messages", false)
    ];

    private static readonly Dictionary<string, FlagSpec> SwitchesByName =
        Switches.ToDictionary(s => s.Name, StringComparer.OrdinalIgnoreCase);

    private static readonly string[] WellKnownPrincipals =
    [
        @"BUILTIN\Administrators",
        @"BUILTIN\Users",
        @"NT AUTHORITY\SYSTEM",
        "Everyone",
        "Authenticated Users"
    ];

    private static readonly (string Mask, string ToolTip)[] PermissionMasks =
    [
        ("F", "Full access"),
        ("M", "Modify access"),
        ("RX", "Read and execute access"),
        ("R", "Read-only access"),
        ("W", "Write-only access"),
        ("D", "Delete access"),
        ("(OI)(CI)F", "Object/Container Inherit + Full access"),
        ("(OI)(CI)M", "Object/Container Inherit + Modify access"),
        ("(OI)(CI)RX", "Object/Container Inherit + Read and execute access"),
        ("(OI)(CI)R", "Object/Container Inherit + Read-only access")
    ];

    private static readonly string[] IntegrityLevels =
    [
        "L", "M", "H", "(OI)(CI)L", "(OI)(CI)M", "(OI)(CI)H"
    ];

    public IReadOnlyList<string> CommandNames => ["icacls", "icacls.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        if (context.PrecedingTokens.Count == 0)
        {
            return context.IsTabCompletion
                ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory)
                : [];
        }

        string? pendingSwitch = null;
        for (var i = 1; i < context.PrecedingTokens.Count; i++)
        {
            var token = context.PrecedingTokens[i];
            if (pendingSwitch is not null)
            {
                pendingSwitch = null;
                continue;
            }

            if (SwitchesByName.TryGetValue(token.Value, out var spec) && spec.TakesValue)
            {
                pendingSwitch = spec.Name;
            }
        }

        if (pendingSwitch is not null)
        {
            if (string.Equals(pendingSwitch, "/grant", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/grant:r", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/deny", StringComparison.OrdinalIgnoreCase))
            {
                var colonIndex = context.ActiveToken.IndexOf(':');
                if (colonIndex >= 0)
                {
                    var principalPrefix = context.ActiveToken[..(colonIndex + 1)];
                    var maskFilter = context.ActiveToken[(colonIndex + 1)..];
                    return CliFormatting.FilterAndRank(PermissionMasks, m => m.Mask, maskFilter, allowSubstring: true)
                        .Select(m => new CliCandidate($"{principalPrefix}{m.Mask}", $"{principalPrefix}{m.Mask}", m.ToolTip))
                        .ToList();
                }

                return CliFormatting.FilterAndRank(WellKnownPrincipals, p => p, context.ActiveToken, allowSubstring: true)
                    .Select(p => new CliCandidate($"{p}:", p, $"Well-known principal ({p})"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/remove", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/remove:g", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/remove:d", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/setowner", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/findsid", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(WellKnownPrincipals, p => p, context.ActiveToken, allowSubstring: true)
                    .Select(p => new CliCandidate(p, p, "Well-known principal"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/setintegritylevel", StringComparison.OrdinalIgnoreCase))
            {
                return CliFormatting.FilterAndRank(IntegrityLevels, l => l, context.ActiveToken, allowSubstring: true)
                    .Select(l => new CliCandidate(l, l, "Integrity level"))
                    .ToList();
            }

            if (string.Equals(pendingSwitch, "/save", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(pendingSwitch, "/restore", StringComparison.OrdinalIgnoreCase))
            {
                return context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory)
                    : [];
            }

            return [];
        }

        if (string.IsNullOrEmpty(context.ActiveToken) || context.ActiveToken.StartsWith("/", StringComparison.Ordinal))
        {
            return CliFormatting.CompleteFlags(Switches, context.ActiveToken, context.IsTabCompletion);
        }

        return [];
    }
}

internal sealed class CertutilCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] Verbs =
    [
        new("-hashfile", "Generate and display cryptographic hash over a file", false),
        new("-store", "Dump certificate store", false),
        new("-verifystore", "Verify certificate in store", false),
        new("-addstore", "Add certificate to store", false),
        new("-delstore", "Delete certificate from store", false),
        new("-viewstore", "Dump certificate store via UI", false),
        new("-repairstore", "Repair key association or update certificate properties", false),
        new("-dump", "Dump configuration information or files", false),
        new("-decode", "Decode Base64-encoded file", false),
        new("-encode", "Encode file to Base64", false),
        new("-decodehex", "Decode hexadecimal-encoded file", false),
        new("-encodehex", "Encode file in hexadecimal", false),
        new("-verify", "Verify certificate, CRL, or chain", false),
        new("-verifyCTL", "Verify AuthRoot or disallowed certificate CTL", false),
        new("-urlcache", "Display or delete URL cache entries", false),
        new("-exportPFX", "Export certificate and private key", false),
        new("-importPFX", "Import certificate and private key", false),
        new("-scinfo", "Display smart card information", false),
        new("-ping", "Ping Active Directory Certificate Services Request interface", false),
        new("-error", "Display error code message text", false),
        new("-getreg", "Display registry value", false),
        new("-setreg", "Set registry value", false),
        new("-pulse", "Pulse autoenrollment event", false),
        new("-syncWithWU", "Synchronize with Windows Update", false)
    ];

    private static readonly FlagSpec[] GlobalOptions =
    [
        new("-user", "Use HKEY_CURRENT_USER keys or certificate store", false),
        new("-enterprise", "Use local machine Enterprise registry certificate store", false),
        new("-f", "Force overwrite", false),
        new("-v", "Verbose operation", false),
        new("-silent", "Use silent flag to acquire crypt context", false),
        new("-split", "Split embedded ASN.1 elements and save to files", false),
        new("-gmt", "Display times as GMT", false),
        new("-seconds", "Display times with seconds and milliseconds", false),
        new("-p", "Password for PFX file", true),
        new("-config", "CA configuration string", true)
    ];

    private static readonly HashSet<string> VerbNames =
        Verbs.Select(v => v.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);

    private static readonly HashSet<string> StoreVerbs = new(StringComparer.OrdinalIgnoreCase)
    {
        "-store", "-verifystore", "-addstore", "-delstore", "-viewstore", "-repairstore"
    };

    private static readonly string[] HashAlgorithms =
    [
        "SHA256", "SHA384", "SHA512", "SHA1", "MD5", "MD4", "MD2"
    ];

    private static readonly string[] CertificateStores =
    [
        "My", "Root", "CA", "Trust", "TrustedPeople", "TrustedPublisher", "AuthRoot", "Disallowed", "AddressBook", "SmartCardRoot"
    ];

    private static readonly string[] UrlCacheOptions = ["split", "delete", "CRL", "OCSP"];

    public IReadOnlyList<string> CommandNames => ["certutil", "certutil.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        string? activeVerb = null;
        string? pendingOption = null;
        var postVerbPositionalCount = 0;

        foreach (var token in context.PrecedingTokens)
        {
            if (pendingOption is not null)
            {
                pendingOption = null;
                continue;
            }

            if (string.Equals(token.Value, "-p", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(token.Value, "-config", StringComparison.OrdinalIgnoreCase))
            {
                pendingOption = token.Value;
                continue;
            }

            if (activeVerb is null && VerbNames.Contains(token.Value))
            {
                activeVerb = token.Value;
                continue;
            }

            if (activeVerb is not null && !token.Value.StartsWith("-", StringComparison.Ordinal))
            {
                postVerbPositionalCount++;
            }
        }

        if (pendingOption is not null)
        {
            // Explicitly fail closed on -p password and -config.
            return [];
        }

        if (activeVerb is null)
        {
            var all = Verbs.Concat(GlobalOptions);
            return CliFormatting.CompleteFlags(all, context.ActiveToken, context.IsTabCompletion);
        }

        if (context.ActiveToken.StartsWith("-", StringComparison.Ordinal))
        {
            return CliFormatting.CompleteFlags(GlobalOptions, context.ActiveToken, context.IsTabCompletion);
        }

        if (string.Equals(activeVerb, "-hashfile", StringComparison.OrdinalIgnoreCase))
        {
            if (postVerbPositionalCount == 0)
            {
                return context.IsTabCompletion
                    ? CliFormatting.CompleteLocalPaths(context.ActiveToken, context.CurrentDirectory)
                    : [];
            }

            if (postVerbPositionalCount == 1)
            {
                return CliFormatting.FilterAndRank(HashAlgorithms, h => h, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                    .Select(h => new CliCandidate(h, h, "Hash algorithm"))
                    .ToList();
            }

            return [];
        }

        if (StoreVerbs.Contains(activeVerb) && postVerbPositionalCount == 0)
        {
            return CliFormatting.FilterAndRank(CertificateStores, s => s, context.ActiveToken, allowSubstring: true)
                .Select(s => new CliCandidate(s, s, "Windows certificate store"))
                .ToList();
        }

        if (string.Equals(activeVerb, "-urlcache", StringComparison.OrdinalIgnoreCase))
        {
            return CliFormatting.FilterAndRank(UrlCacheOptions, o => o, context.ActiveToken, allowSubstring: !context.IsTabCompletion)
                .Select(o => new CliCandidate(o, o, "URL cache option"))
                .ToList();
        }

        return [];
    }
}

internal sealed class DismCommandHandler : ICliCommandHandler
{
    private static readonly FlagSpec[] ImageTargets =
    [
        new("/Online", "Target the currently running operating system", false),
        new("/Image:", "Path to the root directory of an offline Windows image", false),
        new("/Get-WimInfo", "Display information about images in a WIM/VHD file", false),
        new("/Get-ImageInfo", "Display information about images in a WIM/VHD/FFU file", false),
        new("/Mount-Image", "Mount an image from a WIM or VHD file", false),
        new("/Unmount-Image", "Unmount a mounted WIM or VHD image", false),
        new("/Get-MountedImageInfo", "Display information about mounted WIM and VHD images", false),
        new("/Remount-Image", "Recover an orphaned image mount directory", false),
        new("/Cleanup-Mountpoints", "Delete resources associated with corrupted mounted images", false),
        new("/Export-Image", "Export a copy of the specified image to another file", false),
        new("/Apply-Image", "Apply an image to a target directory", false),
        new("/Capture-Image", "Capture an image of a drive to a new WIM file", false)
    ];

    private static readonly FlagSpec[] ServicingCommands =
    [
        new("/Cleanup-Image", "Perform cleanup and recovery operations on the image", false),
        new("/Get-Features", "Display information about all features in a package", false),
        new("/Enable-Feature", "Enable a specific feature in the image", false),
        new("/Disable-Feature", "Disable a specific feature in the image", false),
        new("/Get-FeatureInfo", "Display information about a specific feature", false),
        new("/Get-Capabilities", "Get capabilities in the image", false),
        new("/Add-Capability", "Add one or more capabilities to an image", false),
        new("/Remove-Capability", "Remove a capability from an image", false),
        new("/Get-CapabilityInfo", "Get information about a capability", false),
        new("/Get-Packages", "Display information about all packages in the image", false),
        new("/Add-Package", "Add packages to the image", false),
        new("/Remove-Package", "Remove packages from the image", false),
        new("/Get-Drivers", "Display information about all drivers in the image", false),
        new("/Add-Driver", "Add driver packages to an offline image", false),
        new("/Export-Driver", "Export all third-party driver packages from a Windows image", false),
        new("/Get-ProvisionedAppxPackages", "Display information about provisioned AppX packages", false),
        new("/Remove-ProvisionedAppxPackage", "Remove provisioned AppX packages from the image", false),
        new("/Get-Intl", "Display information about international settings and languages", false),
        new("/Get-Edition", "Display the current edition of the specified image", false),
        new("/Get-TargetEditions", "Display a list of Windows editions that an image can be upgraded to", false)
    ];

    private static readonly FlagSpec[] CleanupImageOptions =
    [
        new("/ScanHealth", "Scan the image for component store corruption", false),
        new("/CheckHealth", "Check whether the image has been flagged as corrupted", false),
        new("/RestoreHealth", "Scan the image for corruption and perform repair operations automatically", false),
        new("/StartComponentCleanup", "Clean up superseded components and reduce component store size", false),
        new("/ResetBase", "Reset the base of superseded components (use with /StartComponentCleanup)", false),
        new("/AnalyzeComponentStore", "Create a report of the size of the component store", false),
        new("/RevertPendingActions", "Revert pending servicing actions", false),
        new("/SPSuperseded", "Remove backup files created during service pack installation", false),
        new("/Source:", "Location of files needed to restore the image", false),
        new("/LimitAccess", "Prevent DISM from contacting Windows Update", false)
    ];

    private static readonly FlagSpec[] FeatureOptions =
    [
        new("/FeatureName:", "Specify the Windows feature name", false),
        new("/All", "Enable all parent features of the specified feature", false),
        new("/Source:", "Location of files needed to restore the feature", false),
        new("/LimitAccess", "Prevent DISM from contacting Windows Update", false),
        new("/NoRestart", "Suppress automatic reboot", false),
        new("/Remove", "Remove a feature without removing its manifest from the image", false)
    ];

    private static readonly FlagSpec[] MountOptions =
    [
        new("/ImageFile:", "Path to WIM or VHD image file", false),
        new("/Index:", "Image index number inside the WIM/VHD file", false),
        new("/Name:", "Image name inside the WIM file", false),
        new("/MountDir:", "Directory path where the image is mounted", false),
        new("/ReadOnly", "Mount the image with read-only permissions", false),
        new("/Commit", "Save changes made to the mounted image", false),
        new("/Discard", "Discard changes made to the mounted image", false)
    ];

    private static readonly FlagSpec[] GlobalOptions =
    [
        new("/Format:Table", "Format output as a table", false),
        new("/Format:List", "Format output as a list", false),
        new("/English", "Display command-line output in English", false),
        new("/Quiet", "Suppress all output except error messages", false),
        new("/NoRestart", "Suppress automatic reboot", false),
        new("/LogPath:", "Specify log file path", false),
        new("/LogLevel:1", "Log errors only", false),
        new("/LogLevel:2", "Log errors and warnings", false),
        new("/LogLevel:3", "Log errors, warnings, and information", false),
        new("/LogLevel:4", "Log errors, warnings, information, and debug output", false),
        new("/ScratchDir:", "Specify temporary directory for extraction during servicing", false)
    ];

    public IReadOnlyList<string> CommandNames => ["dism", "dism.exe"];

    public IReadOnlyList<CliCandidate> GetCandidates(CliCommandContext context, CancellationToken cancellationToken)
    {
        var hasTarget = context.PrecedingTokens.Any(t =>
            string.Equals(t.Value, "/Online", StringComparison.OrdinalIgnoreCase) ||
            t.Value.StartsWith("/Image:", StringComparison.OrdinalIgnoreCase));

        var hasCleanup = context.PrecedingTokens.Any(t =>
            string.Equals(t.Value, "/Cleanup-Image", StringComparison.OrdinalIgnoreCase));

        var hasFeature = context.PrecedingTokens.Any(t =>
            string.Equals(t.Value, "/Enable-Feature", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(t.Value, "/Disable-Feature", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(t.Value, "/Get-FeatureInfo", StringComparison.OrdinalIgnoreCase));

        var hasMount = context.PrecedingTokens.Any(t =>
            string.Equals(t.Value, "/Mount-Image", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(t.Value, "/Unmount-Image", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(t.Value, "/Get-WimInfo", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(t.Value, "/Get-ImageInfo", StringComparison.OrdinalIgnoreCase));

        if (!hasTarget && !hasMount)
        {
            return CliFormatting.CompleteFlags(ImageTargets.Concat(GlobalOptions), context.ActiveToken, context.IsTabCompletion);
        }

        if (hasCleanup)
        {
            return CliFormatting.CompleteFlags(CleanupImageOptions.Concat(GlobalOptions), context.ActiveToken, context.IsTabCompletion);
        }

        if (hasFeature)
        {
            return CliFormatting.CompleteFlags(FeatureOptions.Concat(GlobalOptions), context.ActiveToken, context.IsTabCompletion);
        }

        if (hasMount)
        {
            return CliFormatting.CompleteFlags(MountOptions.Concat(GlobalOptions), context.ActiveToken, context.IsTabCompletion);
        }

        return CliFormatting.CompleteFlags(ServicingCommands.Concat(GlobalOptions), context.ActiveToken, context.IsTabCompletion);
    }
}
