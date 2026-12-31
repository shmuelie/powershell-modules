using System;
using System.Collections;
using System.Collections.Generic;
using System.Management.Automation;

namespace Shmuelie.Windows.Cmdlets;

/// <summary>
/// Restricts by-value URI pipeline input to strings or <see cref="Uri"/> values
/// so objects with identity properties continue binding to the ByName set.
/// </summary>
[AttributeUsage(AttributeTargets.Property | AttributeTargets.Field)]
internal sealed class AppInstallerUriPipelineInputAttribute : ArgumentTransformationAttribute
{
    /// <inheritdoc/>
    public override object Transform(EngineIntrinsics engineIntrinsics, object inputData)
    {
        if (TryNormalize(inputData, out string? normalized))
        {
            return normalized ?? string.Empty;
        }

        if (inputData is IEnumerable sequence && inputData is not string)
        {
            var values = new List<string>();
            foreach (object? item in sequence)
            {
                values.Add(TryNormalize(item, out string? transformed)
                    ? transformed ?? string.Empty
                    : string.Empty);
            }

            return values.ToArray();
        }

        return System.Management.Automation.Internal.AutomationNull.Value;
    }

    private static bool TryNormalize(object? value, out string? normalized)
    {
        normalized = null;
        if (value is null)
        {
            return false;
        }

        PSObject? wrapped = value as PSObject;
        object baseValue = wrapped is null ? value : wrapped.BaseObject;

        switch (baseValue)
        {
            case string s:
                normalized = s;
                return true;
            case Uri uri:
                normalized = uri.OriginalString;
                return true;
            case PSObject nested when TryNormalize(nested, out normalized):
                return true;
            default:
                if (wrapped is not null &&
                    TryNormalizeUriProperty(wrapped, out normalized))
                {
                    return true;
                }

                return false;
        }
    }

    private static bool TryNormalizeUriProperty(PSObject input, out string? normalized)
    {
        normalized = null;
        PSPropertyInfo? uriProperty = input.Properties["Uri"];
        if (uriProperty is null || uriProperty.Value is null)
        {
            return false;
        }

        return TryNormalize(uriProperty.Value, out normalized);
    }
}
