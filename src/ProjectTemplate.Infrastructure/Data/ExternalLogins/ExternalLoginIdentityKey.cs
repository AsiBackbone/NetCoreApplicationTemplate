using System.Globalization;
using System.Text;

namespace ProjectTemplate.Infrastructure.Data.ExternalLogins;

internal static class ExternalLoginIdentityKey
{
    internal const string PropertyName = "ProviderIdentityKey";

    internal const int MaximumSqlServerKeyLength = 720;

    internal static byte[] Create(
        string? databaseProviderName,
        string providerName,
        string providerUserId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(providerName);
        ArgumentException.ThrowIfNullOrWhiteSpace(providerUserId);

        Encoding encoding = string.Equals(
            databaseProviderName,
            "Microsoft.EntityFrameworkCore.SqlServer",
            StringComparison.Ordinal)
            ? Encoding.Unicode
            : Encoding.UTF8;

        byte[] providerNameBytes = encoding.GetBytes(providerName);
        byte[] providerUserIdBytes = encoding.GetBytes(providerUserId);
        byte[] lengthPrefix = Encoding.ASCII.GetBytes(
            providerNameBytes.Length.ToString("X8", CultureInfo.InvariantCulture));
        byte[] identityKey = new byte[
            lengthPrefix.Length + providerNameBytes.Length + providerUserIdBytes.Length];

        lengthPrefix.CopyTo(identityKey, 0);
        providerNameBytes.CopyTo(identityKey, lengthPrefix.Length);
        providerUserIdBytes.CopyTo(identityKey, lengthPrefix.Length + providerNameBytes.Length);

        return identityKey;
    }
}
