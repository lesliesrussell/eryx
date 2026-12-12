# Eryx website

Preview from the repository root with `python3 -m http.server 8000 --directory site`
and open <http://localhost:8000>. The page works directly from the `site`
directory and needs no frontend build tools.

After pushing to the intended GitHub repository:

1. Open **Settings → Pages** and select **GitHub Actions** as the source.
2. Open **Actions → Publish Eryx website** and run the workflow from the default branch.
3. Open the deployment URL shown in the workflow. For a project repository it
   normally has the form `https://OWNER.github.io/REPOSITORY/`.

The manual workflow publishes only the staged site. It adds the actual
repository URL, clone commands, and social metadata when it builds the artifact.
Run it again from the default branch whenever you want to publish an update.
