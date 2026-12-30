//! The AI menu on the now playing screen: what the episode page offers (transcript, summary,
//! questions, chapters, ads) for the episode that's playing.

use crate::components::ask::{use_ask_ready, EpisodeChapters, EpisodeSummary};
use crate::components::context::{EpisodeStatusState, UIState};
use crate::components::i18n::use_translation;
use crate::components::labels::creds;
use crate::components::modal::Modal;
use crate::components::transcript_hits::play_from;
use crate::components::transcript_tools::{use_transcript_tools, TranscriptToolsArgs};
use crate::requests::episode::Episode;
use crate::requests::pod_req::{call_get_ai_status_full, AiStatus};
use wasm_bindgen_futures::spawn_local;
use yew::prelude::*;
use yew_router::prelude::use_location;
use yewdux::prelude::*;

/// Something in the menu would work.
fn offers_anything(status: &AiStatus) -> bool {
    status.transcription_ready || status.ad_detection_available || status.ask_ready
}

#[derive(Properties, PartialEq)]
pub struct AiButtonProps {
    /// Looked up again for each episode, as AI can be switched on and off meanwhile.
    pub episode_id: i32,
    pub on_open: Callback<AiStatus>,
}

/// Opens the menu. Not there unless the server has AI to offer.
#[function_component(AiButton)]
pub fn ai_button(props: &AiButtonProps) -> Html {
    let (i18n, _) = use_translation();
    let status = use_state(AiStatus::default);
    {
        let status = status.clone();
        use_effect_with(props.episode_id, move |_| {
            if let Some((server, api_key, _)) = creds() {
                spawn_local(async move {
                    if let Ok(now) = call_get_ai_status_full(&server, &Some(api_key)).await {
                        status.set(now);
                    }
                });
            }
        });
    }
    if !offers_anything(&status) {
        return html! {};
    }
    let onclick = {
        let (on_open, status) = (props.on_open.clone(), (*status).clone());
        Callback::from(move |e: MouseEvent| {
            e.stop_propagation();
            on_open.emit(status.clone());
        })
    };
    let label = AttrValue::from(i18n.t("ai_settings.enable_ai"));
    html! {
        <button type="button" class="player-btn" {onclick} title={label.clone()} aria-label={label} aria-haspopup="dialog">
            <i class="ph ph-sparkle"></i>
        </button>
    }
}

#[derive(Properties, PartialEq)]
pub struct AiMenuProps {
    pub episode: Episode,
    pub status: AiStatus,
    pub on_close: Callback<()>,
    /// Open the player's chapter list instead.
    pub on_chapters: Callback<()>,
}

/// Give it the episode as key, so nothing of the last one is left when the next starts.
#[function_component(AiMenu)]
pub fn ai_menu(props: &AiMenuProps) -> Html {
    let (i18n, _) = use_translation();
    let ask_ready = use_ask_ready();
    let (id, is_youtube) = (props.episode.episodeid, props.episode.is_youtube);
    let (server_name, api_key, _) = creds().unwrap_or_default();
    let downloaded = *use_selector_with_deps(
        |s: &EpisodeStatusState, id| s.downloaded_episodes.is_server_download(*id),
        id,
    );
    let has_feed = *use_selector(|s: &UIState| s.episode_transcript.as_ref().is_some_and(|t| !t.is_empty()));
    let chapters = *use_selector(|s: &UIState| s.episode_chapters.as_ref().map_or(0, |c| c.len()));
    let chapters_from = use_selector(|s: &UIState| (s.episode_chapters_from.clone(), s.episode_chapters_approximate));
    let tools = use_transcript_tools(TranscriptToolsArgs {
        episode_id: id,
        is_youtube,
        episode_title: props.episode.episodetitle.clone(),
        server_name,
        api_key,
        ai_available: props.status.transcription_ready,
        ads_available: props.status.ad_detection_available,
        // The episode page is the place for files.
        can_upload: false,
        downloaded,
        has_feed,
    });

    // Asking about the episode opens a page, which the player would cover.
    let path = use_location().map(|l| l.path().to_string()).unwrap_or_default();
    {
        let (opened_on, on_close) = (use_state(|| path.clone()), props.on_close.clone());
        use_effect_with(path, move |path| {
            if *path != *opened_on {
                on_close.emit(());
                Dispatch::<UIState>::global().reduce_mut(|s| s.is_expanded = false);
            }
        });
    }

    let on_seek = {
        let episode = props.episode.clone();
        Callback::from(move |(t, e): (f64, MouseEvent)| play_from(episode.clone(), t, e))
    };
    let to_chapters = props.on_chapters.reform(|_: MouseEvent| ());
    let no_transcript = tools.loaded && !tools.generated && tools.uploaded.is_none() && !has_feed;
    let made = chapters > 0 && chapters_from.0.as_deref() == Some("generated");
    // What is made from a transcript asks again whether it can be, once there is a new one.
    let fresh = |part: &str| format!("{part}-{}", tools.changes);
    html! {
        <Modal title={i18n.t("ai_settings.enable_ai")} subtitle={Some(AttrValue::from(props.episode.episodetitle.clone()))}
            icon={Some(AttrValue::Static("ph-sparkle"))} on_close={props.on_close.clone()}>
            <div class="player-ai">
                <section class="ask-card">
                    <header class="ask-card-head">
                        <h3><i class="ph ph-scroll"></i>{ i18n.t("episode.transcript") }</h3>
                        if tools.has_actions { <div class="ask-card-tools">{ tools.actions.clone() }</div> }
                    </header>
                    if no_transcript && ask_ready && !is_youtube {
                        <p class="ask-fine">{ i18n.t("ask.needs_transcript") }</p>
                    }
                    <div class="tt">{ tools.panels.clone() }</div>
                </section>
                if !is_youtube {
                    <EpisodeSummary key={fresh("summary")} episode_id={id} {on_seek} />
                    if chapters > 0 {
                        <section class="ask-card">
                            <header class="ask-card-head">
                                <h3><i class="ph ph-list-numbers"></i>{ i18n.t("audio.chapters") }</h3>
                                <div class="ask-card-tools">
                                    <button type="button" class="inbox-tool ask-tool" onclick={to_chapters}>
                                        <i class="ph ph-list-numbers"></i>
                                        <span>{ i18n.t("ask.show_chapters").replace("{count}", &chapters.to_string()) }</span>
                                    </button>
                                </div>
                            </header>
                            if made {
                                <EpisodeChapters key={fresh("made")} episode_id={id} made=true approximate={chapters_from.1} in_player=true />
                            }
                        </section>
                    } else {
                        <EpisodeChapters key={fresh("chapters")} episode_id={id} in_player=true />
                    }
                }
            </div>
        </Modal>
    }
}
