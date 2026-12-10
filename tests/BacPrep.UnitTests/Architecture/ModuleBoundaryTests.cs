using System.Reflection;
using System.Xml.Linq;
using Microsoft.EntityFrameworkCore;

namespace BacPrep.UnitTests.Architecture;

/// <summary>
/// The rules of ADR-001 (modular monolith), checked on every build:
/// modules never reference each other, and entities and DbContexts stay internal.
/// </summary>
public sealed class ModuleBoundaryTests
{
    private const string ModulePrefix = "BacPrep.Modules.";

    [Fact]
    public void ModuleProjectsDoNotReferenceOtherModules()
    {
        var modulesFolder = Path.Combine(FindRepositoryRoot(), "src", "Modules");
        var violations = new List<string>();

        foreach (var project in Directory.EnumerateFiles(modulesFolder, "*.csproj", SearchOption.AllDirectories))
        {
            var moduleReferences = XDocument.Load(project)
                .Descendants("ProjectReference")
                .Select(reference => (string?)reference.Attribute("Include") ?? string.Empty)
                .Where(include => include.Contains(ModulePrefix, StringComparison.Ordinal));

            violations.AddRange(moduleReferences.Select(include => Path.GetFileName(project) + " -> " + include));
        }

        Assert.Empty(violations);
    }

    [Theory]
    [InlineData("Content")]
    [InlineData("Practice")]
    [InlineData("Students")]
    [InlineData("Notifications")]
    public void ModuleAssemblyDoesNotUseOtherModules(string module)
    {
        var assembly = LoadModule(module);

        var otherModules = assembly.GetReferencedAssemblies()
            .Select(reference => reference.Name ?? string.Empty)
            .Where(name => name.StartsWith(ModulePrefix, StringComparison.Ordinal));

        Assert.Empty(otherModules);
    }

    [Theory]
    [InlineData("Content")]
    [InlineData("Practice")]
    [InlineData("Students")]
    [InlineData("Notifications")]
    public void EntitiesAndDbContextsAreNotPublic(string module)
    {
        var assembly = LoadModule(module);

        var leaks = assembly.GetExportedTypes()
            .Where(type => typeof(DbContext).IsAssignableFrom(type)
                || (type.Namespace ?? string.Empty).EndsWith(".Domain", StringComparison.Ordinal))
            .Select(type => type.FullName);

        Assert.Empty(leaks);
    }

    private static Assembly LoadModule(string module) =>
        Assembly.Load(new AssemblyName(ModulePrefix + module));

    // Walks up from the test output folder to the folder that holds BacPrep.slnx.
    private static string FindRepositoryRoot()
    {
        var folder = new DirectoryInfo(AppContext.BaseDirectory);
        while (folder is not null && !File.Exists(Path.Combine(folder.FullName, "BacPrep.slnx")))
        {
            folder = folder.Parent;
        }

        return folder?.FullName
            ?? throw new InvalidOperationException("BacPrep.slnx not found above " + AppContext.BaseDirectory);
    }
}
