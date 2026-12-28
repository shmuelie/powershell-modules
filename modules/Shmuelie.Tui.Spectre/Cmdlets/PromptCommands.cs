using System.Collections.ObjectModel;
using System.Management.Automation;

namespace Shmuelie.Tui.Spectre;

internal sealed class PromptChoiceItem
{
    public PromptChoiceItem(object original, string displayText)
    {
        Original = original;
        DisplayText = displayText;
    }

    public object Original { get; }
    public string DisplayText { get; }

    public static PromptChoiceItem[] Wrap(object[] choices, string? displayProperty)
    {
        var items = new PromptChoiceItem[choices.Length];
        for (int i = 0; i < choices.Length; i++)
        {
            object raw = choices[i];
            string label;
            if (!string.IsNullOrWhiteSpace(displayProperty))
            {
                PSObject pso = PSObject.AsPSObject(raw);
                label = pso.Properties[displayProperty]?.Value?.ToString() ?? raw.ToString() ?? string.Empty;
            }
            else
            {
                label = raw.ToString() ?? string.Empty;
            }

            items[i] = new PromptChoiceItem(raw, label);
        }

        return items;
    }
}

[Cmdlet(VerbsCommunications.Read, "SpectreText", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Read-SpectreText.html")]
[OutputType(typeof(string))]
public sealed class ReadSpectreTextCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNullOrEmpty]
    public string Prompt { get; set; } = string.Empty;

    [Parameter]
    public string? DefaultValue { get; set; }

    [Parameter]
    public SwitchParameter Secret { get; set; }

    [Parameter]
    public char? Mask { get; set; }

    [Parameter]
    public SwitchParameter AllowEmpty { get; set; }

    [Parameter]
    public string[]? Choices { get; set; }

    [Parameter]
    public ScriptBlock? ValidateScript { get; set; }

    [Parameter]
    public string ValidationErrorMessage { get; set; } = "Invalid input.";

    protected override void EndProcessing()
    {
        try
        {
            Func<string, bool>? validator = ValidateScript is null
                ? null
                : candidate =>
                {
                    Collection<PSObject> res = ValidateScript.Invoke(candidate);
                    return res.Count > 0 && LanguagePrimitives.IsTrue(res[0]);
                };

            string answer = SpectreModuleInitializer.EnsureEngine().ReadText(
                Prompt,
                DefaultValue,
                Secret.IsPresent,
                Mask,
                AllowEmpty.IsPresent,
                Choices,
                validator,
                ValidationErrorMessage);
            WriteObject(answer);
        }
        catch (InvalidOperationException ex)
        {
            ThrowTerminatingError(new ErrorRecord(ex, "SpectreNonInteractiveHost", ErrorCategory.InvalidOperation, Prompt));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreReadTextFailed", ErrorCategory.ReadError, Prompt));
        }
    }
}

[Cmdlet(VerbsCommunications.Read, "SpectreConfirm", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Read-SpectreConfirm.html")]
[OutputType(typeof(bool))]
public sealed class ReadSpectreConfirmCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNullOrEmpty]
    public string Prompt { get; set; } = string.Empty;

    [Parameter]
    public bool DefaultValue { get; set; } = true;

    protected override void EndProcessing()
    {
        try
        {
            WriteObject(SpectreModuleInitializer.EnsureEngine().ReadConfirm(Prompt, DefaultValue));
        }
        catch (InvalidOperationException ex)
        {
            ThrowTerminatingError(new ErrorRecord(ex, "SpectreNonInteractiveHost", ErrorCategory.InvalidOperation, Prompt));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreReadConfirmFailed", ErrorCategory.ReadError, Prompt));
        }
    }
}

[Cmdlet(VerbsCommunications.Read, "SpectreSelection", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Read-SpectreSelection.html")]
[OutputType(typeof(object))]
public sealed class ReadSpectreSelectionCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNullOrEmpty]
    public string Title { get; set; } = string.Empty;

    [Parameter(Mandatory = true, Position = 1)]
    [ValidateNotNullOrEmpty]
    public object[] Choices { get; set; } = Array.Empty<object>();

    [Parameter]
    public string? DisplayProperty { get; set; }

    [Parameter]
    [ValidateRange(3, 200)]
    public int PageSize { get; set; } = 10;

    [Parameter]
    public SwitchParameter EnableSearch { get; set; }

    [Parameter]
    public string? SearchPlaceholderText { get; set; }

    [Parameter]
    public string? MoreChoicesText { get; set; }

    [Parameter]
    public SwitchParameter WrapAround { get; set; }

    protected override void EndProcessing()
    {
        try
        {
            PromptChoiceItem[] wrapped = PromptChoiceItem.Wrap(Choices, DisplayProperty);
            PromptChoiceItem selected = SpectreModuleInitializer.EnsureEngine().ReadSelection(
                Title,
                wrapped,
                static item => item.DisplayText,
                PageSize,
                EnableSearch.IsPresent,
                SearchPlaceholderText,
                MoreChoicesText,
                WrapAround.IsPresent);
            WriteObject(selected.Original);
        }
        catch (InvalidOperationException ex)
        {
            ThrowTerminatingError(new ErrorRecord(ex, "SpectreNonInteractiveHost", ErrorCategory.InvalidOperation, Title));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreReadSelectionFailed", ErrorCategory.ReadError, Title));
        }
    }
}

[Cmdlet(VerbsCommunications.Read, "SpectreMultiSelection", HelpUri = "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/Read-SpectreMultiSelection.html")]
[OutputType(typeof(object))]
public sealed class ReadSpectreMultiSelectionCommand : PSCmdlet
{
    [Parameter(Mandatory = true, Position = 0)]
    [ValidateNotNullOrEmpty]
    public string Title { get; set; } = string.Empty;

    [Parameter(Mandatory = true, Position = 1)]
    [ValidateNotNullOrEmpty]
    public object[] Choices { get; set; } = Array.Empty<object>();

    [Parameter]
    public string? DisplayProperty { get; set; }

    [Parameter]
    [ValidateRange(3, 200)]
    public int PageSize { get; set; } = 10;

    [Parameter]
    public SwitchParameter Optional { get; set; }

    [Parameter]
    public string? InstructionsText { get; set; }

    [Parameter]
    public string? MoreChoicesText { get; set; }

    [Parameter]
    public SwitchParameter WrapAround { get; set; }

    protected override void EndProcessing()
    {
        try
        {
            PromptChoiceItem[] wrapped = PromptChoiceItem.Wrap(Choices, DisplayProperty);
            IReadOnlyList<PromptChoiceItem> selected = SpectreModuleInitializer.EnsureEngine().ReadMultiSelection(
                Title,
                wrapped,
                static item => item.DisplayText,
                PageSize,
                required: !Optional.IsPresent,
                InstructionsText,
                MoreChoicesText,
                WrapAround.IsPresent);
            foreach (PromptChoiceItem item in selected)
            {
                WriteObject(item.Original);
            }
        }
        catch (InvalidOperationException ex)
        {
            ThrowTerminatingError(new ErrorRecord(ex, "SpectreNonInteractiveHost", ErrorCategory.InvalidOperation, Title));
        }
        catch (Exception ex)
        {
            WriteError(new ErrorRecord(ex, "SpectreReadMultiSelectionFailed", ErrorCategory.ReadError, Title));
        }
    }
}
