# ---- build stage: full SDK, thrown away at the end ----
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src

# Restore first, using only the files that affect restore (layer caching)
COPY Directory.Build.props Directory.Packages.props .editorconfig ./
COPY src/BacPrep.Api/BacPrep.Api.csproj src/BacPrep.Api/
COPY src/Modules/BacPrep.Modules.Content/BacPrep.Modules.Content.csproj src/Modules/BacPrep.Modules.Content/
COPY src/Modules/BacPrep.Modules.Practice/BacPrep.Modules.Practice.csproj src/Modules/BacPrep.Modules.Practice/
COPY src/Modules/BacPrep.Modules.Students/BacPrep.Modules.Students.csproj src/Modules/BacPrep.Modules.Students/
COPY src/Modules/BacPrep.Modules.Notifications/BacPrep.Modules.Notifications.csproj src/Modules/BacPrep.Modules.Notifications/
RUN dotnet restore src/BacPrep.Api/BacPrep.Api.csproj

# Then the source, and publish
COPY src/ src/
RUN dotnet publish src/BacPrep.Api/BacPrep.Api.csproj -c Release -o /app/publish --no-restore /p:UseAppHost=false

# ---- runtime stage: ASP.NET runtime only, no SDK ----
FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS final
WORKDIR /app
USER $APP_UID
EXPOSE 8080
COPY --from=build /app/publish .
ENTRYPOINT ["dotnet", "BacPrep.Api.dll"]