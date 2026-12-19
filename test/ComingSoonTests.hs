-- | The minimal launch: the production site in the 'ComingSoon' publication
-- mode.
--
-- These tests load the site exactly as the CLI does ('loadSite', the
-- owner's settings), so they describe what @site build@ and @site manifest@
-- publish today. Fixture trees check that the mode withholds content
-- whatever @content/@ holds, and that it never links to a missing résumé.
module ComingSoonTests (comingSoonTests) where

import Control.Monad (forM_)
import Data.Aeson qualified as Json
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as LBS
import Data.List (isInfixOf, isPrefixOf, sort)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import System.FilePath ((</>))
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.HUnit (assertBool, testCase, (@?=))

import Site.Assets (assetOutput, coreAssets, portfolioAssets)
import Site.Build
import Site.Discovery (robotsTxt)
import Site.Layout (renderPage)
import Site.Manifest (Entry (..), manifestEntries)
import Site.Page (GeneratedFile (..), Page (..), Site (..))
import Site.Pages.Home (ComingSoonCopy (..), comingSoonCopy)
import Site.Path (outputText)
import Site.Routes
import Site.Settings (Publication (..), Settings (..), ownerSettings)
import Site.Validate (attributeValues)

import ContentTests (articleJson, listFiles, projectJson, svg, withSource)
import PublicationMode (loadPortfolioSite)

comingSoonTests :: TestTree
comingSoonTests =
  testGroup "Coming Soon publication (the minimal launch)"
    [ productionTests
    , navigationTests
    , homepageTests
    , fixtureTests
    ]

--------------------------------------------------------------------------------
-- Helpers

-- | The production site, loaded exactly as the CLI loads it.
productionSite :: IO Site
productionSite = loadSite "."

render :: Site -> Route -> T.Text
render s route =
  case filter ((== route) . pageRoute) (sitePages s) of
    [p] -> TE.decodeUtf8 (LBS.toStrict (renderPage (siteConfig s) p))
    _ -> error ("no page for " <> show route)

renderAll :: Site -> [(Route, T.Text)]
renderAll s = fmap (\p -> (pageRoute p, render s (pageRoute p))) (sitePages s)

-- | The published output paths, from the same validation @site manifest@
-- runs.
manifestOf :: FilePath -> Site -> IO [String]
manifestOf root s = do
  report <- checkSite BuildConfig { sourceRoot = root, outputDir = root </> "dist" } s
  pure (fmap (outputText . entryOutput) (manifestEntries (checkManifest report)))

between :: T.Text -> T.Text -> T.Text -> T.Text
between start end = fst . T.breakOn end . snd . T.breakOn start

mainOf, headerOf, footerOf :: T.Text -> T.Text
mainOf = between "<main" "</main>"
headerOf = between "<header" "</header>"
footerOf = between "<footer" "</footer>"

count :: T.Text -> T.Text -> Int
count needle haystack = length (T.breakOnAll needle haystack)

-- | The @href@ of every link with the given class, in document order.
linkTargets :: T.Text -> T.Text -> [T.Text]
linkTargets cls html =
  fmap (T.takeWhile (/= '"') . T.drop (T.length marker) . snd) (T.breakOnAll marker html)
  where
    marker = "class=\"" <> cls <> "\" href=\""

-- | Text content: tags dropped, Brigid's entities decoded.
textOf :: T.Text -> T.Text
textOf = decode . T.concat . fmap (T.drop 1 . T.dropWhile (/= '>')) . T.splitOn "<" . ("<>" <>)
  where
    decode =
      T.replace "&#38;" "&" . T.replace "&#62;" ">" . T.replace "&#60;" "<"
        . T.replace "&#34;" "\"" . T.replace "&#39;" "'"

assetPaths :: [a] -> (a -> Either e b) -> (b -> String) -> [String]
assetPaths xs f g = foldMap (either (const []) (pure . g) . f) xs

withheldPrefixes :: [String]
withheldPrefixes = [ "work/", "writing/", "media/" ]

--------------------------------------------------------------------------------
-- What production publishes

productionTests :: TestTree
productionTests =
  testGroup "production output"
    [ testCase "the owner's settings select the Coming Soon mode" $
        settingsPublication ownerSettings @?= ComingSoon
    , testCase "exactly the homepage, About and the 404 document are pages" $ do
        s <- productionSite
        sort (fmap pageRoute (sitePages s)) @?= sort [Home, About, NotFound]
    , testCase "the manifest is exactly the launch allowlist" $ do
        s <- productionSite
        outputs <- manifestOf "." s
        let assets = assetPaths coreAssets assetOutput outputText
        sort outputs @?= sort ([ "404.html", "about/index.html", "index.html", "resume.pdf", "robots.txt", "sitemap.xml" ] <> assets)
    , testCase "no Work, Writing, project media, article media or Work script is published" $ do
        s <- productionSite
        outputs <- manifestOf "." s
        forM_ outputs $ \path ->
          assertBool path (not (any (`isPrefixOf` path) withheldPrefixes))
        forM_ (assetPaths portfolioAssets assetOutput outputText) $ \path ->
          assertBool path (path `notElem` outputs)
        -- the résumé is the only media file
        length (siteMedia s) @?= 1
        assertBool "résumé published" ("resume.pdf" `elem` outputs)
    , testCase "the sitemap lists exactly the published pages" $ do
        s <- productionSite
        fmap generatedPath (siteGenerated s) @?= [ "robots.txt", "sitemap.xml" ]
        sitemapOf s @?=
          T.unlines
            [ "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            , "<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">"
            , "  <url><loc>https://tylerbaum.dev/</loc></url>"
            , "  <url><loc>https://tylerbaum.dev/about/</loc></url>"
            , "</urlset>"
            ]
    , testCase "the site stays indexable: robots.txt allows everything; pages are canonical, not noindex" $ do
        s <- productionSite
        robotsOf s @?= robotsTxt ownerSettings
        assertBool "no Disallow" (not ("Disallow" `T.isInfixOf` robotsOf s))
        forM_ [ (Home, "https://tylerbaum.dev/"), (About, "https://tylerbaum.dev/about/") ] $ \(route, url) -> do
          let html = render s route
          assertBool (show route <> " canonical") (("<link rel=\"canonical\" href=\"" <> url <> "\"/>") `T.isInfixOf` html)
          assertBool (show route <> " indexable") (not ("noindex" `T.isInfixOf` html))
    , testCase "no page links to, or mentions the path of, a withheld section" $ do
        s <- productionSite
        forM_ (renderAll s) $ \(route, html) ->
          forM_ [ "/work/", "/writing/", "/media/", "work-filter" ] $ \frag ->
            assertBool (show route <> ": " <> T.unpack frag) (not (frag `T.isInfixOf` html))
    , testCase "a fresh build writes exactly the manifest, and no source formats" $ do
        resume <- BS.readFile "content/resume.pdf"
        withSource [ ("content/resume.pdf", resume) ] $ \root -> do
          s <- loadSite root
          outputs <- manifestOf root s
          _ <- buildSite BuildConfig { sourceRoot = root, outputDir = root </> "out" } s
          files <- listFiles (root </> "out")
          sort files @?= sort (".personal-site-output" : outputs)
          assertBool (show files) (not (any (\f -> any (`isInfixOf` f) [".md", ".json", ".blk", ".hs"]) files))
    , testCase "switching the mode back to Portfolio publishes the portfolio again" $ do
        s <- loadPortfolioSite "."
        let routes = fmap pageRoute (sitePages s)
        forM_ [ WorkIndex, WritingIndex, WorkDetail (slug "black"), WorkDetail (slug "brigid"), WorkDetail (slug "paranoia-engine") ] $ \route ->
          assertBool (show route) (route `elem` routes)
    ]
  where
    slug = either (error . show) id . mkSlug
    sitemapOf = generatedContentsOf "sitemap.xml"
    robotsOf = generatedContentsOf "robots.txt"

generatedContentsOf :: FilePath -> Site -> T.Text
generatedContentsOf path s =
  T.concat (fmap generatedContents (filter ((== path) . generatedPath) (siteGenerated s)))

--------------------------------------------------------------------------------
-- Navigation, résumé and Contact on every page

navigationTests :: TestTree
navigationTests =
  testGroup "navigation, résumé and Contact"
    [ testCase "every page's navigation is Home, About, Resume, Contact" $ do
        s <- productionSite
        forM_ (renderAll s) $ \(route, html) -> do
          let header = headerOf html
          linkTargets "site-nav__link" header @?= [ "/", "/about/", "/resume.pdf", "#contact" ]
          forM_ [ "Work", "Writing" ] $ \label ->
            assertBool (show route <> " no " <> T.unpack label) (not ((">" <> label <> "<") `T.isInfixOf` header))
          -- four links fit one row either side of the monogram on phones
          assertBool (show route <> " body class") ("<body class=\"page\">" `T.isInfixOf` html)
    , testCase "only page links are current: Home on the homepage, About on About, none on the 404" $ do
        s <- productionSite
        forM_ [ (Home, ["Home"]), (About, ["About"]), (NotFound, []) ] $ \(route, current) -> do
          let header = headerOf (render s route)
          count "aria-current=\"page\"" header @?= length current
          forM_ current $ \label ->
            assertBool (show route) (("aria-current=\"page\">" <> label <> "</a>") `T.isInfixOf` header)
    , testCase "every résumé link opens the PDF in a new tab, safely, and says so" $ do
        s <- productionSite
        forM_ (renderAll s) $ \(route, html) -> do
          let links = drop 1 (T.splitOn "href=\"/resume.pdf\"" html)
          assertBool (show route <> " has résumé links") (length links >= 2)
          forM_ links $ \rest -> do
            let attrs = T.takeWhile (/= '>') rest
                inner = fst (T.breakOn "</a>" rest)
            assertBool (show route <> " target") ("target=\"_blank\"" `T.isInfixOf` attrs)
            assertBool (show route <> " rel") ("rel=\"noopener noreferrer\"" `T.isInfixOf` attrs)
            assertBool (show route <> " note") ("<span class=\"visually-hidden\"> (PDF, opens in a new tab)</span>" `T.isInfixOf` inner)
    , testCase "every page has one Contact target, in its footer, with the verified destinations" $ do
        s <- productionSite
        forM_ (renderAll s) $ \(route, html) -> do
          count "id=\"contact\"" html @?= 1
          let footer = footerOf html
              contact = between "id=\"contact\"" "</section>" footer
          assertBool (show route <> " contact in footer") ("id=\"contact\"" `T.isInfixOf` footer)
          attributeValues "href" contact @?=
            [ "https://github.com/AugmenTab", "https://www.linkedin.com/in/thebaum/", "mailto:tyler.baum@protonmail.com" ]
    , testCase "the footer's site links are About and Resume, the same on every page" $ do
        s <- productionSite
        let withoutCurrent = T.replace " aria-current=\"page\"" "" . footerOf
        forM_ (renderAll s) $ \(_, html) -> do
          linkTargets "site-footer__link" (footerOf html) @?= [ "/about/", "/resume.pdf" ]
          -- one structure everywhere: only aria-current may differ
          withoutCurrent html @?= withoutCurrent (render s NotFound)
    ]

--------------------------------------------------------------------------------
-- The homepage

homepageTests :: TestTree
homepageTests =
  testGroup "homepage"
    [ testCase "the main content is the hero, then Coming Soon, on the stage, and nothing else" $ do
        s <- productionSite
        let page = mainOf (render s Home)
            tags = fmap (T.takeWhile (/= '>') . snd) (T.breakOnAll "<section " page)
            ids = fmap (T.takeWhile (/= '"') . T.drop 4 . snd . T.breakOn "id=\"") tags
        ids @?= [ "top", "coming-soon" ]
        count "class=\"stage\"" page @?= 1
        forM_ [ "project-card", "selected-work", "philosophy", "writing-preview", "feature", "Black", "Brigid", "Paranoia" ] $ \frag ->
          assertBool (T.unpack frag) (not (frag `T.isInfixOf` page))
    , testCase "the hero keeps its identity: role, name, thesis and disciplines" $ do
        s <- productionSite
        let hero = textOf (between "id=\"top\"" "</section>" (render s Home))
        forM_ [ "Software Engineer", "Tyler", "Baum", "Building precise systems for ambitious ideas.", "Language design", "Systems engineering", "Audio technology", "Simulation" ] $ \frag ->
          assertBool (T.unpack frag) (frag `T.isInfixOf` hero)
    , testCase "the hero's only action is About me (no link to withheld work)" $ do
        s <- productionSite
        let hero = between "id=\"top\"" "</section>" (render s Home)
        attributeValues "href" hero @?= [ "/about/" ]
        assertBool "no primary button in the hero" (not ("button--primary" `T.isInfixOf` hero))
    , testCase "Coming Soon carries the approved copy and links to the résumé and Contact" $ do
        s <- productionSite
        let section = between "id=\"coming-soon\"" "</section>" (render s Home)
        comingSoonHeading comingSoonCopy @?= "More to come."
        comingSoonBody comingSoonCopy @?= "I’m preparing a selection of engineering projects and technical writing. In the meantime, you can find my résumé and contact details here."
        assertBool "heading" ("<h2 class=\"coming-soon__title\" id=\"coming-soon-title\">More to come.</h2>" `T.isInfixOf` section)
        assertBool "body" (comingSoonBody comingSoonCopy `T.isInfixOf` textOf section)
        attributeValues "href" section @?= [ "/resume.pdf", "#contact" ]
        assertBool "résumé is the primary action" ("class=\"button button--primary\" href=\"/resume.pdf\"" `T.isInfixOf` section)
        assertBool "contact is the secondary action" ("class=\"button button--secondary\" href=\"#contact\"" `T.isInfixOf` section)
        assertBool "labelled by its heading" ("aria-labelledby=\"coming-soon-title\"" `T.isInfixOf` render s Home)
    , testCase "one h1, and heading levels never skip" $ do
        s <- productionSite
        forM_ (renderAll s) $ \(route, html) -> do
          let levels = [ read [c] :: Int | (_, rest) <- T.breakOnAll "<h" html
                                         , Just (c, _) <- [T.uncons (T.drop 2 rest)], c `elem` ("123456" :: String) ]
          length (filter (== 1) levels) @?= 1
          take 1 levels @?= [1]
          forM_ (zip levels (drop 1 levels)) $ \(a, b) ->
            assertBool (show route <> ": h" <> show a <> " then h" <> show b) (b <= a + 1)
    ]

--------------------------------------------------------------------------------
-- Fixture trees

fixtureTests :: TestTree
fixtureTests =
  testGroup "whatever content/ holds"
    [ testCase "published, featured projects and articles are still withheld" $
        withSource
          [ ("content/projects/demo/project.json", projectJson "demo" [("featured_order", Just (Json.Number 1))])
          , ("content/projects/demo/body.md", "## About\n\nText.\n")
          , ("content/projects/demo/card.svg", svg)
          , ("content/writing/post/article.json", articleJson "post" "published")
          , ("content/writing/post/body.md", "## Part\n\nText.\n")
          ] $ \root -> do
          s <- loadSite root
          outputs <- manifestOf root s
          sort (fmap pageRoute (sitePages s)) @?= sort [Home, About, NotFound]
          forM_ outputs $ \path -> assertBool path (not (any (`isPrefixOf` path) withheldPrefixes))
          forM_ (renderAll s) $ \(route, html) ->
            forM_ [ "demo", "post", "/work/", "/writing/" ] $ \frag ->
              assertBool (show route <> ": " <> T.unpack frag) (not (frag `T.isInfixOf` html))
    , testCase "without a résumé there is no Resume link or résumé button anywhere" $
        withSource [] $ \root -> do
          s <- loadSite root
          outputs <- manifestOf root s
          assertBool "no resume.pdf output" ("resume.pdf" `notElem` outputs)
          forM_ (renderAll s) $ \(route, html) -> do
            linkTargets "site-nav__link" (headerOf html) @?= [ "/", "/about/", "#contact" ]
            assertBool (show route) (not ("resume" `T.isInfixOf` T.toLower html))
          attributeValues "href" (between "id=\"coming-soon\"" "</section>" (render s Home)) @?= [ "#contact" ]
    ]
