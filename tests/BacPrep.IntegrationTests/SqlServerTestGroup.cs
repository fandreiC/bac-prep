namespace BacPrep.IntegrationTests;

/// <summary>
/// xUnit collection: every test class marked with
/// <c>[Collection(SqlServerTestGroup.Name)]</c> shares one <see cref="SqlServerApiFactory"/>,
/// so SQL Server starts once per test run instead of once per class.
/// </summary>
[CollectionDefinition(Name)]
public sealed class SqlServerTestGroup : ICollectionFixture<SqlServerApiFactory>
{
    public const string Name = "SQL Server";
}
