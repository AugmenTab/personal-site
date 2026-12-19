-- | The publication mode the test suites run in.
--
-- Production builds use the owner's mode ('ownerSettings', currently
-- 'ComingSoon'). Most suites test the content pipeline itself (projects,
-- dossiers, Writing, Selected Work), which only the 'Portfolio' mode
-- publishes, so they load sites through these helpers and say so
-- explicitly. Production-mode assertions live in "ComingSoonTests" and load
-- the site exactly as the CLI does ('loadSite').
module PublicationMode
  ( portfolioSettings
  , loadPortfolioSite
  , portfolioSiteFrom
  ) where

import Site.Build (loadSiteWith)
import Site.Content.Types (Content)
import Site.Definition (siteFromSettings)
import Site.Page (Site)
import Site.Settings (Publication (..), Settings (..), ownerSettings)

-- | The owner's settings, publishing the full portfolio.
portfolioSettings :: Settings
portfolioSettings = ownerSettings { settingsPublication = Portfolio }

-- | 'Site.Build.loadSite' in the Portfolio mode.
loadPortfolioSite :: FilePath -> IO Site
loadPortfolioSite = loadSiteWith portfolioSettings

-- | 'Site.Definition.siteFrom' in the Portfolio mode.
portfolioSiteFrom :: Content -> Site
portfolioSiteFrom = siteFromSettings portfolioSettings
