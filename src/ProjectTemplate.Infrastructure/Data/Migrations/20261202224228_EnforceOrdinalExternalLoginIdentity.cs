using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace ProjectTemplate.Infrastructure.Data.Migrations;

/// <inheritdoc />
public partial class _20261202224228_EnforceOrdinalExternalLoginIdentity : Migration
{
    /// <inheritdoc />
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropIndex(
            name: "IX_ExternalLoginAccounts_NormalizedProviderName_ProviderUserId",
            table: "ExternalLoginAccounts");

        migrationBuilder.AddColumn<byte[]>(
            name: "ProviderIdentityKey",
            table: "ExternalLoginAccounts",
            type: "BLOB",
            maxLength: 720,
            nullable: true);

        migrationBuilder.Sql(
            """
            UPDATE "ExternalLoginAccounts"
            SET "ProviderIdentityKey" = CAST(
                CAST(printf('%08X', length(CAST("ProviderName" AS BLOB))) AS BLOB)
                || CAST("ProviderName" AS BLOB)
                || CAST("ProviderUserId" AS BLOB)
                AS BLOB)
            """);

        migrationBuilder.AlterColumn<byte[]>(
            name: "ProviderIdentityKey",
            table: "ExternalLoginAccounts",
            type: "BLOB",
            maxLength: 720,
            nullable: false,
            oldClrType: typeof(byte[]),
            oldType: "BLOB",
            oldMaxLength: 720,
            oldNullable: true);

        migrationBuilder.CreateIndex(
            name: "IX_ExternalLoginAccounts_NormalizedProviderName",
            table: "ExternalLoginAccounts",
            column: "NormalizedProviderName");

        migrationBuilder.CreateIndex(
            name: "IX_ExternalLoginAccounts_ProviderIdentityKey",
            table: "ExternalLoginAccounts",
            column: "ProviderIdentityKey",
            unique: true);
    }

    /// <inheritdoc />
    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropIndex(
            name: "IX_ExternalLoginAccounts_NormalizedProviderName",
            table: "ExternalLoginAccounts");

        migrationBuilder.DropIndex(
            name: "IX_ExternalLoginAccounts_ProviderIdentityKey",
            table: "ExternalLoginAccounts");

        migrationBuilder.DropColumn(
            name: "ProviderIdentityKey",
            table: "ExternalLoginAccounts");

        migrationBuilder.CreateIndex(
            name: "IX_ExternalLoginAccounts_NormalizedProviderName_ProviderUserId",
            table: "ExternalLoginAccounts",
            columns: new[] { "NormalizedProviderName", "ProviderUserId" },
            unique: true);
    }
}
