-- | The site: every page and file, derived from the loaded content.
--
-- Publication filtering happens here and only here, at two levels:
--
-- 1. The publication mode ('Publication', in "Site.Settings") decides which
--    sections exist. 'ComingSoon' generates the homepage, About, the 404
--    document, the résumé and the discovery files, and nothing from the
--    Work or Writing sections. 'Portfolio' generates everything below.
-- 2. Within the Portfolio mode, draft projects and articles produce no
--    route, card, navigation entry, sitemap entry or media file. The
--    Writing index always exists (an empty state until an article is
--    published).
--
-- In both modes the Resume link exists only when @content/resume.pdf@
-- exists, and the asset list, fixed pages and discovery files (sitemap,
-- robots.txt) are explicit.
module Site.Definition
  ( siteFrom
  , siteFromSettings
  , siteConfiguration
  ) where

import Ogma qualified

import Site.Assets (Asset, coreAssets, portfolioAssets)
import Site.Content.Types
import Site.Discovery (discoveryFiles)
import Site.Page (Page (..), Site (..), SiteConfig (..))
import Site.Pages.About qualified as About
import Site.Pages.Home qualified as Home
import Site.Pages.NotFound qualified as NotFound
import Site.Pages.Work qualified as Work
import Site.Pages.Writing qualified as Writing
import Site.Settings (Publication (..), Settings (..), ownerSettings)

siteConfiguration :: Settings -> Content -> SiteConfig
siteConfiguration settings content =
  SiteConfig
    { siteSettings = settings
    , siteName = settingsName settings
    , siteLanguage = Ogma.simpleBCP_47 Ogma.English
    , siteResumeUrl = fmap (\m -> mediaUrl (mediaOwner m) (mediaPath m)) (contentResume content)
    }

-- | The production site: the owner's settings, including their publication
-- mode.
siteFrom :: Content -> Site
siteFrom = siteFromSettings ownerSettings

-- | The site for the given settings (tests and previews choose a mode
-- explicitly).
siteFromSettings :: Settings -> Content -> Site
siteFromSettings settings content =
  let
    config = siteConfiguration settings content
    resume = maybe [] pure (contentResume content)
    home = Home.page config (Home.homeContent (settingsPublication settings) content)
    fixedPages = [ About.page config, NotFound.page config ]
    sections =
      case settingsPublication settings of
        ComingSoon -> comingSoonSections
        Portfolio -> portfolioSections config content
    pages = home : sectionPages sections <> fixedPages
  in
    Site
      { siteConfig = config
      , sitePages = pages
      , siteAssets = coreAssets <> sectionAssets sections
      , siteMedia = sectionMedia sections <> resume
      , siteGenerated = discoveryFiles settings (fmap pageRoute pages)
      , siteWarnings = contentWarnings content
      }

-- | What a publication mode adds to the homepage, About, 404 and résumé.
data Sections =
  Sections
    { sectionPages :: [Page]
    , sectionAssets :: [Asset]
    , sectionMedia :: [MediaFile]
    }

-- | The Coming Soon mode publishes no section of its own.
comingSoonSections :: Sections
comingSoonSections =
  Sections
    { sectionPages = []
    , sectionAssets = []
    , sectionMedia = []
    }

-- | The Work and Writing sections: published projects and articles only.
-- The Writing index always exists (post-Phase 07 update 1): with no
-- published articles it is a "Coming soon." page, never fake entries.
portfolioSections :: SiteConfig -> Content -> Sections
portfolioSections config content =
  let
    projects = publishedProjects content
    articles = publishedArticles content
  in
    Sections
      { sectionPages =
          [ Work.indexPage config projects ]
            <> fmap (Work.projectPage config) projects
            <> [ Writing.indexPage config articles ]
            <> fmap (Writing.articlePage config) articles
      , sectionAssets = portfolioAssets
      , sectionMedia = concatMap projectMedia projects <> concatMap articleMedia articles
      }
