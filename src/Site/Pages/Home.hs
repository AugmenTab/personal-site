{-# LANGUAGE DataKinds #-}

-- | The homepage: the approved Phase 00 arrival, then what the publication
-- mode ("Site.Settings") publishes.
--
-- __Coming Soon__ (the minimal launch):
--
-- 1. the cinematic stage: the hero and, in the place the Black teaser used
--    to occupy, a restrained Coming Soon section with links to the résumé
--    and the Contact section, over the reconstructed artwork.
--
-- __Portfolio__ (a scrolling composition that grows quieter as it goes):
--
-- 1. the cinematic stage: the hero, over the reconstructed artwork;
-- 2. Selected Work: the featured projects, from content (@featured_order@);
-- 3. Engineering Philosophy: a short typographic statement;
-- 4. Writing: recent published articles, only when there are any.
--
-- There is no hard-coded project feature in either mode: what the homepage
-- shows about a project comes from its published content record
-- ("Site.Content.Types"), and featuring one is optional. Contact is not a
-- section here: it is the shared footer of every page ("Site.Layout"). The
-- personal profile is the About page.
--
-- Copy whose 'CopyStatus' is 'DraftCopy' awaits owner review (see README
-- "Homepage copy").
module Site.Pages.Home
  ( -- * The page
    page
  , HomeContent (..)
  , PortfolioHome (..)
  , homeContent
    -- * Editorial copy (exported for review and tests)
  , CopyStatus (..)
  , Introduction (..)
  , introduction
  , ComingSoonCopy (..)
  , comingSoonCopy
  , Philosophy (..)
  , Principle (..)
  , philosophy
  , writingPreviewLimit
  ) where

import Data.List.NonEmpty qualified as NEL
import Data.Text qualified as T
import Integer (Positive)

import Brigid.HTML.Attributes qualified as A
import Brigid.HTML.Elements qualified as E
import Brigid.HTML.Types qualified as HTML
import Brigid.Types qualified as B

import Site.Assets qualified as Asset
import Site.Components (HeadingLevel (..), decorativeImage, projectCard, sectionHeading)
import Site.Content.Types
import Site.Layout (documentLinkAttributes, resumeNote)
import Site.Page (CopyStatus (..), Layout (..), Page (..), SiteConfig (..))
import Site.Routes (Route (About, Home, WorkIndex, WritingArticle, WritingIndex), contactId, elementId, routeUrl)
import Site.Settings (Publication (..), Settings (..), ownerSettings)

--------------------------------------------------------------------------------
-- Content

-- | What the homepage shows, derived from the publication mode and the
-- loaded content.
data HomeContent
  = ComingSoonHome
    -- ^ The hero and the Coming Soon section; nothing from content.
  | PortfolioHome PortfolioHome
    -- ^ The hero, then the sections drawn from published content.

data PortfolioHome =
  PortfolioHomeSections
    { portfolioSelected :: [Project]
      -- ^ Published featured projects, in featured order.
    , portfolioArticles :: [Article]
      -- ^ The most recent published articles (at most 'writingPreviewLimit').
    }

-- | How many articles the Writing preview lists.
writingPreviewLimit :: Int
writingPreviewLimit = 3

-- | The homepage's view of the content. Publication filtering and ordering
-- come from "Site.Content.Types"; nothing here re-sorts or re-filters. The
-- Coming Soon homepage draws nothing from content.
homeContent :: Publication -> Content -> HomeContent
homeContent publication content =
  case publication of
    ComingSoon -> ComingSoonHome
    Portfolio ->
      PortfolioHome
        PortfolioHomeSections
          { portfolioSelected = featuredProjects content
          , portfolioArticles = take writingPreviewLimit (publishedArticles content)
          }

--------------------------------------------------------------------------------
-- The page

page :: SiteConfig -> HomeContent -> Page
page config home =
  Page
    { pageRoute = Home
    , pageTitle = "Tyler Baum — Software Engineer"
    , pageDescription = "Software engineer building programming languages, AI-assisted development tools, type-safe libraries, and deterministic simulations."
    , pageLayout = Stage
    , pageMain =
        case home of
          ComingSoonHome ->
            [ stage NoPrimaryAction [ comingSoonSection (siteResumeUrl config) ] ]
          PortfolioHome sections ->
            let
              selected = portfolioSelected sections
              articles = portfolioArticles sections
              primary =
                case selected of
                  [] -> ExploreWorkIndex
                  _ -> ExploreSelectedWork
            in
              [ stage primary [] ]
                <> foldMap (pure . selectedWork) (nonEmptyList selected)
                <> [ philosophySection ]
                <> foldMap (pure . writingPreview) (nonEmptyList articles)
    }

-- | The list, when it has at least one element.
nonEmptyList :: [a] -> Maybe [a]
nonEmptyList xs =
  case xs of
    [] -> Nothing
    _ -> Just xs

--------------------------------------------------------------------------------
-- Introduction (hero copy)

-- | The homepage introduction: the one place its copy is maintained. The
-- hero's layout is approved and frozen; only this copy may change.
data Introduction =
  Introduction
    { introStatus :: CopyStatus
    , introRole :: T.Text
    , introGivenName :: T.Text
    , introFamilyName :: T.Text
    , introThesis :: T.Text
      -- ^ Working copy, from the approved homepage render.
    , introDisciplines :: [T.Text]
    }

introduction :: Introduction
introduction =
  Introduction
    { introStatus = FinalCopy
    , introRole = "Software Engineer"
    , introGivenName = "Tyler"
    , introFamilyName = "Baum"
    , introThesis = settingsThesis ownerSettings
    , introDisciplines = [ "Language design", "Systems engineering", "Audio technology", "Simulation" ]
    }

--------------------------------------------------------------------------------
-- Stage: hero (and, in the Coming Soon mode, the Coming Soon section)

-- | The hero's primary call to action, beside the secondary "About me".
data PrimaryAction
  = ExploreSelectedWork
    -- ^ Scroll to Selected Work on this page.
  | ExploreWorkIndex
    -- ^ Open the Work index (no featured projects to scroll to).
  | NoPrimaryAction
    -- ^ The Coming Soon mode: the section below the hero carries the
    -- primary actions (the résumé and Contact).

-- | The opening "stage": the approved render's artwork (eclipse, cloud banks,
-- both architectural clusters, corner fans), reconstructed with all text and
-- UI removed and cut into three feathered plates. At 1100px and wider they
-- tile back into the original composition; narrower, the side plates slide
-- inward. One art layer sits behind the hero and whatever follows it on the
-- stage.
stage :: PrimaryAction -> [E.ChildHTML E.Division E.Main] -> E.ChildHTML E.Main grandparent
stage primary following =
  E.div [ A.class_ "stage" ]
    ( [ E.div [ A.class_ "stage__art", A.aria_hidden True ]
          [ E.img
              [ A.class_ "stage__plate stage__plate--centre"
              , A.src (Asset.assetUrl Asset.heroPlateCentre)
              , A.alt ""
              , A.width (646 :: Positive)
              , A.height (800 :: Positive)
              , A.fetchpriority HTML.FetchHigh
              ]
          , decorativeImage "stage__plate stage__plate--left" Asset.heroPlateLeft 640 800
          , decorativeImage "stage__plate stage__plate--right" Asset.heroPlateRight 640 800
          , E.div [ A.class_ "stage__veil" ] []
          ]
      , hero primary
      ]
        <> following
    )

hero :: PrimaryAction -> E.ChildHTML E.Division grandparent
hero primary =
  E.section [ A.class_ "hero", A.id topId, A.aria_labelledby (NEL.singleton heroTitleId) ]
    [ E.div [ A.class_ "hero__content" ]
        [ E.p [ A.class_ "hero__role" ] [ E.text (introRole introduction) ]
        , E.h1 [ A.class_ "hero__name", A.id heroTitleId ]
            [ E.span [ A.class_ "hero__name-word" ] [ E.text (introGivenName introduction) ]
            , E.text " "
            , E.span [ A.class_ "hero__name-word" ] [ E.text (introFamilyName introduction) ]
            ]
        , -- Art Deco rule with a central diamond (CSS); the monogram appears
          -- only in the navigation medallion.
          E.div [ A.class_ "hero__divider", A.aria_hidden True ]
            [ E.span [ A.class_ "hero__divider-diamond" ] [] ]
        , E.p [ A.class_ "hero__thesis" ] [ E.text (introThesis introduction) ]
        , E.ul [ A.class_ "hero__disciplines", A.aria_label "Areas of work" ]
            (fmap (\d -> E.li [] [ E.text d ]) (introDisciplines introduction))
        , -- The primary action (Portfolio only) leads to Selected Work, or
          -- the Work index when there are no featured cards. The secondary
          -- action introduces the author on the dedicated About page.
          E.div [ A.class_ "hero__actions" ]
            ( primaryAction primary
                <> [ E.a [ A.class_ "button button--secondary", A.href (routeUrl About) ]
                       [ E.span [ A.class_ "button__label" ] [ E.text "About me" ] ]
                   ]
            )
        ]
    ]

primaryAction :: PrimaryAction -> [E.ChildHTML E.Division grandparent]
primaryAction primary =
  let
    button target =
      [ E.a [ A.class_ "button button--primary", target ]
          [ E.span [ A.class_ "button__label" ] [ E.text "Explore selected work" ] ]
      ]
  in
    case primary of
      ExploreSelectedWork -> button (A.href selectedWorkId)
      ExploreWorkIndex -> button (A.href (routeUrl WorkIndex))
      NoPrimaryAction -> []

--------------------------------------------------------------------------------
-- Coming Soon

-- | The Coming Soon section's copy.
data ComingSoonCopy =
  ComingSoonCopy
    { comingSoonStatus :: CopyStatus
    , comingSoonHeading :: T.Text
    , comingSoonBody :: T.Text
    }

-- | Owner-approved launch copy.
comingSoonCopy :: ComingSoonCopy
comingSoonCopy =
  ComingSoonCopy
    { comingSoonStatus = FinalCopy
    , comingSoonHeading = "More to come."
    , comingSoonBody = "I’m preparing a selection of engineering projects and technical writing. In the meantime, you can find my résumé and contact details here."
    }

-- | A restrained, framed note in the Black teaser's former place on the
-- stage: the heading, the body, and two actions. The résumé opens in a new
-- tab (and is offered only when a résumé PDF is published, so the section
-- never links to a missing file); Contact jumps to this page's footer.
comingSoonSection :: Maybe B.RawURL -> E.ChildHTML E.Division grandparent
comingSoonSection resume =
  E.section [ A.class_ "coming-soon", A.id comingSoonId, A.aria_labelledby (NEL.singleton comingSoonTitleId) ]
    [ E.div [ A.class_ "coming-soon__frame" ]
        [ E.h2 [ A.class_ "coming-soon__title", A.id comingSoonTitleId ] [ E.text (comingSoonHeading comingSoonCopy) ]
        , E.div [ A.class_ "coming-soon__rule", A.aria_hidden True ]
            [ E.span [ A.class_ "coming-soon__rule-diamond" ] [] ]
        , E.p [ A.class_ "coming-soon__body" ] [ E.text (comingSoonBody comingSoonCopy) ]
        , E.div [ A.class_ "coming-soon__actions" ]
            ( fmap resumeButton (maybe [] pure resume)
                <> [ E.a [ A.class_ "button button--secondary", A.href contactId ]
                       [ E.span [ A.class_ "button__label" ] [ E.text "Get in touch" ] ]
                   ]
            )
        ]
    ]
  where
    resumeButton url =
      E.a ( A.class_ "button button--primary" : documentLinkAttributes url )
        [ E.span [ A.class_ "button__label" ] [ E.text "View resume" ]
        , E.span [ A.class_ "visually-hidden" ] [ E.text (" " <> resumeNote) ]
        ]

--------------------------------------------------------------------------------
-- Selected Work

selectedWork :: [Project] -> E.ChildHTML E.Main grandparent
selectedWork projects =
  E.section [ A.class_ "work work--home", A.id selectedWorkId, A.aria_labelledby (NEL.singleton workTitleId) ]
    [ sectionHeading [] workTitleId "Selected Work"
    , E.ul [ A.class_ (HTML.Class ("work__list work__list--home work__list--count-" <> T.pack (show (min 3 (length projects))))) ]
        (fmap (\project -> E.li [ A.class_ "work__item" ] [ projectCard Level3 project ]) projects)
    , E.p [ A.class_ "work__more" ]
        [ E.a [ A.href (routeUrl WorkIndex) ]
            [ E.text "All projects"
            , E.span [ A.class_ "work__more-arrow", A.aria_hidden True ] [ E.text " →" ]
            ]
        ]
    ]

--------------------------------------------------------------------------------
-- Engineering Philosophy

data Principle =
  Principle
    { principleTitle :: T.Text
    , principleText :: T.Text
    }

data Philosophy =
  Philosophy
    { philosophyStatus :: CopyStatus
    , philosophyLabel :: T.Text
    , philosophyHeading :: T.Text
    , philosophyLede :: T.Text
    , philosophyPrinciples :: [Principle]
    }

-- | Owner-approved editorial copy.
philosophy :: Philosophy
philosophy =
  Philosophy
    { philosophyStatus = FinalCopy
    , philosophyLabel = "Engineering philosophy"
    , philosophyHeading = "Confidence isn't evidence."
    , philosophyLede = "A program can compile, an AI agent can sound certain, and a task can be marked complete while the important thing is still wrong. I want tools that make it easier to establish what actually happened than to take anyone's word for it."
    , philosophyPrinciples =
        [ Principle "Put the checks in the system."
            "If a type checker, contract, or automated test can enforce a rule, it shouldn't depend on someone remembering it during review. The more routine failures the machinery can catch, the more attention is left for the difficult parts."
        , Principle "Define what finished means."
            "There isn't one universal completion gate. A compiler might need a proof, an engine might need a reproducible replay, and a product might need someone to actually use it. Decide what evidence counts for the work at hand, and make that evidence inspectable."
        , Principle "Give agents responsibility with boundaries."
            "I want AI agents to take on substantial engineering work, not just suggest the next few lines. That means giving them room to act, reliable ways to check their results, and constraints they cannot quietly redefine."
        , Principle "Choose tools on merit, not familiarity."
            "A language doesn't need to be popular to be the right choice. Sometimes the best tool for a problem is Haskell, Mercury, or something most engineers have never heard of. I'm happy to take the time to learn an unfamiliar tool if it offers a real advantage. Being unusual isn't a virtue on its own, but neither is being conventional."
        ]
    }

philosophySection :: E.ChildHTML E.Main grandparent
philosophySection =
  E.section [ A.class_ "philosophy", A.id philosophyId, A.aria_labelledby (NEL.singleton philosophyTitleId) ]
    [ E.div [ A.class_ "philosophy__inner" ]
        [ E.p [ A.class_ "philosophy__label" ] [ E.text (philosophyLabel philosophy) ]
        , E.h2 [ A.class_ "philosophy__title", A.id philosophyTitleId ] [ E.text (philosophyHeading philosophy) ]
        , E.div [ A.class_ "philosophy__rule", A.aria_hidden True ] [ E.span [ A.class_ "philosophy__rule-diamond" ] [] ]
        , E.p [ A.class_ "philosophy__lede" ] [ E.text (philosophyLede philosophy) ]
        , E.ul [ A.class_ "philosophy__principles" ]
            (zipWith principle [ "I", "II", "III", "IV", "V" ] (philosophyPrinciples philosophy))
        ]
    ]
  where
    principle numeral p =
      E.li [ A.class_ "philosophy__principle" ]
        [ E.span [ A.class_ "philosophy__numeral", A.aria_hidden True ] [ E.text numeral ]
        , E.h3 [ A.class_ "philosophy__principle-title" ] [ E.text (principleTitle p) ]
        , E.p [ A.class_ "philosophy__principle-text" ] [ E.text (principleText p) ]
        ]

--------------------------------------------------------------------------------
-- Writing preview (only with published articles)

writingPreview :: [Article] -> E.ChildHTML E.Main grandparent
writingPreview articles =
  E.section [ A.class_ "writing-preview", A.id writingId, A.aria_labelledby (NEL.singleton writingTitleId) ]
    [ sectionHeading ["section-title--quiet"] writingTitleId "Writing"
    , E.ul [ A.class_ "writing-preview__list" ] (fmap entry articles)
    , E.p [ A.class_ "work__more" ]
        [ E.a [ A.href (routeUrl WritingIndex) ]
            [ E.text "All writing"
            , E.span [ A.class_ "work__more-arrow", A.aria_hidden True ] [ E.text " →" ]
            ]
        ]
    ]
  where
    entry article =
      E.li [ A.class_ "writing-preview__item" ]
        [ E.p [ A.class_ "writing-preview__date" ] [ E.text (maybe "" id (articleDate article)) ]
        , E.div [ A.class_ "writing-preview__body" ]
            [ E.h3 [ A.class_ "writing-preview__title" ] [ E.text (articleTitle article) ]
            , E.p [ A.class_ "writing-preview__summary" ] [ E.text (articleSummary article) ]
            , E.a [ A.class_ "writing-preview__link", A.href (routeUrl (WritingArticle (articleSlug article))) ]
                [ E.text "Read"
                , E.span [ A.class_ "visually-hidden" ] [ E.text (": " <> articleTitle article) ]
                , E.span [ A.class_ "work__more-arrow", A.aria_hidden True ] [ E.text " →" ]
                ]
            ]
        ]

--------------------------------------------------------------------------------
-- Ids

topId, heroTitleId, comingSoonId, comingSoonTitleId, selectedWorkId, workTitleId, philosophyId, philosophyTitleId, writingId, writingTitleId :: B.Id
topId = elementId "top"
heroTitleId = elementId "hero-title"
comingSoonId = elementId "coming-soon"
comingSoonTitleId = elementId "coming-soon-title"
selectedWorkId = elementId "selected-work"
workTitleId = elementId "work-title"
philosophyId = elementId "philosophy"
philosophyTitleId = elementId "philosophy-title"
writingId = elementId "writing"
writingTitleId = elementId "writing-title"
