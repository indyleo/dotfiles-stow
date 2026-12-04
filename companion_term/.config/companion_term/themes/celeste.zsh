# ============================================================
# companion_term theme: celeste
# A two-hander: Madeline is anxious, determined, and kind; Badeline
# is blunt, protective, and mean-but-caring. Unlabelled lines use the
# Madeline prefix; explicit "Badeline:" lines keep their own speaker label.
#
# Mechanics: success-count chapters, a golden-strawberry first-run
# remark, switchable B-Side dialogue, checkpoint streaks, and
# Theo/Granny/Mr. Oshiro cameos. Every dialogue family has both voices;
# B-Side pools override A-Side pools selectively.
# HUD: the strawberry/death display is rendered by Oh My Posh (see
# set_poshcontext in .zshrc), not by $RPROMPT. This theme just exposes
# the counters (_companion_total_commands, _companion_total_failures,
# _celeste_bside, _celeste_chapter) that the bridge reads.
# Theme body uses plain assignments because the file is sourced in a function.
# ============================================================

COMPANION_THEME_NAME="celeste"
COMPANION_PREFIX="Madeline"
COMPANION_COLOR_PRE="1;35"
COMPANION_COLOR_OK="1;36"
COMPANION_COLOR_ERR="1;31"
COMPANION_COLOR_QUOTE="1;33"
COMPANION_COLOR_VERBOSE="2"

# Persistent scalar state: do not reset chapter or B-Side on reload.
: ${_celeste_chapter:=1}
: ${_celeste_bside:=0}
: ${_celeste_assist:=0}
: ${_celeste_bside_unlocked:=0}
: ${_celeste_farewell:=0}
if (( ! $+parameters[_celeste_cassettes] )); then
    typeset -ga _celeste_cassettes=()
fi
_celeste_progress_file="${XDG_STATE_HOME:-$HOME/.local/state}/companion_term/celeste-progress"

celeste_chapters=(
    "Forsaken City"
    "Old Site"
    "Celestial Resort"
    "Golden Ridge"
    "Mirror Temple"
    "Reflection"
    "The Summit"
    "Core"
)

# ------------------------------------------------------------
# Generic dialogue: both climbers get their own lines.
# ------------------------------------------------------------
celeste_pre_other=(
    "Badeline: Stop hovering. Press enter. The mountain won't climb itself."
    "One screen at a time. I'm scared, but I'm still here."
    "Badeline: You're hesitating. Fine. Hesitate while moving."
    "Deep breath. I can do the next small thing."
    "Badeline: Check the landing before you dash. I am not carrying you."
    "No checkpoint behind this one. Be careful. Be bold. Both."
    "Badeline: Hands on the keyboard. Eyes on the route. Go."
    "I've done harder things than this. I think. Okay, I have."
)
celeste_post_other=(
    "Made it. I'm trying not to turn one success into a whole speech."
    "Badeline: Huh. You stuck the landing. Don't get smug."
    "That's a checkpoint. I can breathe now."
    "Badeline: Clean enough. I saw the wobble; we're not discussing it."
    "Okay. Okay! That worked. I'm allowed to be proud."
    "Badeline: Another room cleared. Keep your momentum."
    "The summit is still up there, but so am I."
    "Badeline: You did the thing. Try not to make me say it twice."
)

# ------------------------------------------------------------
# Failures by exit status. Each pool is genuinely shared dialogue.
# ------------------------------------------------------------
celeste_fail_generic=(
    "That was a fall. Respawn, adjust, go again."
    "Badeline: Told you. Not meanly. Okay, a little meanly. Get up."
    "I didn't fail as a person. I found a spike. Now I know where it is."
    "Badeline: Wrong jump. Right idea. Try again, and look first."
    "The error is information. Annoying information, but information."
    "I can be frustrated and keep going. Both fit."
    "Badeline: Stop staring at the error. Read it, fix it, move."
    "Deaths are rehearsals. I can take another try."
)
celeste_fail_notfound=(
    "That command isn't on this mountain. I'll check the map."
    "Badeline: It's not there. You typoed. Admit it and fix it."
    "No such path. We took a wrong turn; we can turn around."
    "Badeline: Lost already? Fine. I'll watch the route while you search."
)
celeste_fail_interrupt=(
    "Stopped mid-climb. That's allowed. Resting is part of it."
    "Badeline: Quitting? No. Pausing. Say pausing."
    "I cancelled it. I can come back when I'm ready."
    "Badeline: Good. You chose to stop instead of forcing a bad jump."
)
celeste_fail_perm=(
    "A locked door. Maybe there's another route."
    "Badeline: Permission denied. Don't kick the door; find the key."
    "That ledge is off limits to us. For now."
    "Badeline: You don't have access. That's a boundary, not a challenge."
)
celeste_fail_kill=(
    "Something knocked us off the wall. Not your fault. Probably."
    "Badeline: Process got killed. Annoying. Check what pulled the rope."
    "Gone mid-air. I'll take a breath and try again."
    "Badeline: Get your footing. We are not letting one crash end the climb."
)
celeste_fail_segfault=(
    "Segfault. We touched memory that wasn't ours, and the wall bit back."
    "Badeline: That pointer was a terrible foothold. Inspect it."
    "Core dumped. That's one for the death counter."
    "I don't understand the crash yet. I can slow down and find out."
)

# ------------------------------------------------------------
# Streaks are checkpoints: plant a flag on a clean run, regroup in a rough room.
# ------------------------------------------------------------
celeste_streak_ok=(
    "Flag planted. I didn't get here by accident; I kept choosing the next step."
    "Badeline: That's a real run. Don't get cocky; keep your grip."
    "Checkpoint reached. I'm proud, and I'm letting myself feel it."
    "Badeline: Look at you, holding the route. Fine. I'm impressed."
)
celeste_streak_fail=(
    "Rough room. I'll sit at this checkpoint, breathe, and read the pattern."
    "Badeline: Three falls means the room is teaching you something. Pay attention."
    "This stretch is hard, not impossible. I'll try one jump at a time."
    "Badeline: Plant the flag, reset your hands, and stop repeating the same mistake."
)

# Supporting cast is interleaved with the two climbers.
celeste_rare=(
    "Sometimes I talk to the part of me that doubts everything. We're getting along."
    "Badeline: You don't have to like the fear. Just stop pretending it isn't there."
    "Theo: Camera's out. Hold still; this view deserves proof."
    "I'm not afraid of the summit. I'm afraid of how much I want it."
    "Granny says the mountain doesn't care how fast you climb. She's annoyingly right."
    "Badeline: Strawberries are optional. The smug little fruit knows that."
    "Mr. Oshiro: A little dusting, please. The dust is not going to remove itself."
    "You don't have to be fearless. Just keep moving."
    "Badeline: We both get to be tired. That's not the same as giving up."
    "Theo: Got the shot. You look less doomed than you feel."
    "I used to think I had to leave the doubts behind. Turns out they climb too."
    "Granny: Take the scenic route once in a while. The view won't bite."
    "Badeline: Keep your eyes open. This mountain has more than one way to surprise you."
    "Mr. Oshiro: There. Much tidier. Now, if only the guests would stop falling."
    "The bird keeps showing me the way. I should probably start listening sooner."
    "Badeline: Crystal Hearts don't come from rushing. Look around. Think."
    "Theo: If I get trapped in another crystal, at least make the photo interesting."
    "The cassette is playing in the next room. I can hear the rhythm from here."
    "Badeline: The wind is pushing. Lean into it; fighting every gust is exhausting."
    "Granny: You keep looking up. Try looking at the view right where you are."
)
celeste_danger=(
    "Badeline: This one cannot be undone. For once I'm the cautious one. Stop."
    "No checkpoint before this. If it goes wrong, it stays wrong."
    "That command could take the whole mountain with it. I need to be sure."
    "Badeline: Don't confuse being brave with being careless. Read the command."
    "Madeline's rule: look before you dash. Please look."
    "Badeline: I can be the voice that says no. Listen to me this time."
)

# ------------------------------------------------------------
# Category pools. Badeline gets direct lines throughout, not just quotes.
# ------------------------------------------------------------
celeste_pre_sudo=(
    "Badeline: Ropes off. Fine, but check every foothold twice."
    "Root. A lot of power for one mountain. I'm nervous."
    "Badeline: Admin mode. Don't dash into anything you can't take back."
)
celeste_post_sudo=(
    "Root actions done. Everything's still standing."
    "Badeline: No disaster. Keep it that way."
    "Back to normal permissions. That felt like a high-altitude detour."
)
celeste_pre_git=(
    "Badeline: Make a checkpoint before you start rearranging the mountain."
    "Version control. A place to return when I take a wrong turn."
    "Badeline: Another commit? Make the message say what actually changed."
)
celeste_post_git=(
    "History updated. We can always return to this checkpoint."
    "Badeline: Commit landed. Good. Don't make me ask where the branch went."
    "Git done. The summit log has one more entry."
)
celeste_pre_rm=(
    "Deleting. No respawn for what goes missing. Be sure."
    "Badeline: Check the path. I am not helping you recover the wrong directory."
    "Clearing the trail. Don't remove the safe ledge you're standing on."
)
celeste_post_rm=(
    "Removed. No going back, so don't look back."
    "Badeline: Gone means gone. I checked the target; you should have too."
    "The pack is lighter. I hope we meant to drop that."
)
celeste_pre_cd=(
    "Badeline: New room. Look at the walls before you move."
    "Moving to a new area. I'll keep track of the way back."
    "Off to another room. Please don't get lost; Badeline won't fetch you."
)
celeste_post_cd=(
    "New room. Same climber."
    "Badeline: You're here. Stop looking behind you and scout ahead."
    "We've arrived. I'll take a second to look around."
)
celeste_pre_package=(
    "Badeline: More gear? Tell me you checked what depends on it."
    "Dependencies are weight in my pack that I forgot I agreed to carry."
    "Installing. It'll be a short wait. Probably longer than that."
)
celeste_post_package=(
    "Gear packed. Now remember where you put it."
    "Badeline: Installed. If it breaks the route, we're rolling it back."
    "The pack is heavier, but so are our options."
)
celeste_pre_aur=(
    "The AUR: climbing gear made by strangers. Read the PKGBUILD. Please."
    "Badeline: You didn't read it, did you. Of course you didn't. Read it."
    "Building from user packages. Trust, but double-check the rope."
)
celeste_post_aur=(
    "Package built. We'll find out together if it holds weight."
    "Badeline: A stranger tied this knot. Inspect it before trusting it."
    "AUR done. I hope they tied the knots right."
)
celeste_pre_web=(
    "Badeline: Starting a server. Watch the logs; don't just admire localhost."
    "Web dev: so many tiny platforms, so many things that could shift."
    "Spinning up localhost. A world for one climber."
)
celeste_post_web=(
    "It built. Even the CSS held together, which feels like luck."
    "Badeline: Server's up. Now test the route instead of declaring victory."
    "Web task cleared. Let's look in the console before celebrating."
)
celeste_pre_python=(
    "Python. A smooth path, until the indentation changes."
    "Badeline: Activate the venv. I am not debugging your environment for you."
    "Running a script. I hope I remembered the right interpreter."
)
celeste_post_python=(
    "Script done, no traceback. Suspicious, but nice."
    "Badeline: It ran. Check the output before you call it finished."
    "Python finished. Calm ground for once."
)
celeste_pre_c=(
    "C. Every pointer is a ledge you're trusting with your weight."
    "Badeline: Manual memory management. Keep track of what you own."
    "The compiler will have opinions. I'll try to listen."
)
celeste_post_c=(
    "Compiled. No segfault yet. Don't test the ledge too hard."
    "Badeline: It linked. Don't start celebrating until you test it."
    "It worked! Let's not tempt fate."
)
celeste_pre_zig=(
    "Zig. Fewer hidden hazards, more visible ones. That's honest at least."
    "Badeline: Comptime means plan the route before you climb it."
)
celeste_post_zig=(
    "Zig built. Nothing was hiding from us."
    "Badeline: Tidy route, tidy binary. Acceptable."
)
celeste_pre_lua=(
    "Lua. Small, light, and counted from one. Like packing carefully."
    "Badeline: Tables everywhere. Don't lose track of what's inside them."
)
celeste_post_lua=(
    "Lua finished. A tiny language, a tidy summit."
    "Badeline: Nothing returned nil. Don't jinx the next run."
)
celeste_pre_go=(
    "Go. A flat trail with a very quick pace. Mind the error handling."
    "Badeline: if err != nil. Handle it. Don't step over it."
)
celeste_post_go=(
    "Go build done. Fast. Almost too fast."
    "Badeline: One static binary. Easy to carry; still test it."
)
celeste_pre_cargo=(
    "Rust. The borrow checker is like a belayer: strict, but it keeps you alive."
    "Badeline: Cargo build. Wait for the compiler; don't yank the rope."
)
celeste_post_cargo=(
    "Compiled. The borrow checker let us through. Thank it."
    "Badeline: Cargo finished. No warnings. You may look pleased for a second."
)
celeste_pre_shell=(
    "Shell script. Quote your variables; one missing quote and you slip."
    "Badeline: Sourcing changes the environment. Know what you're importing."
)
celeste_post_shell=(
    "Script complete. Whatever it did, it didn't fall off the wall."
    "Badeline: Environment shifted. Check the variables before moving on."
)
celeste_pre_quickshell=(
    "Badeline: Reloading the bar again? You said that three reloads ago."
    "QML. Tuning the little things that make the mountain home."
)
celeste_post_quickshell=(
    "Bar reloaded. It looks nice. Yes, still tweakable."
    "Badeline: A pixel moved. Try not to rebuild the whole mountain for it."
)
celeste_pre_make=(
    "Make. An old trail with a lot of tabs on it."
    "Badeline: Targets and prerequisites. Read the route before you run it."
)
celeste_post_make=(
    "Make finished. Every target reached."
    "Badeline: The old path still works. Don't change it just to feel busy."
)
celeste_pre_just=(
    "Just. A recipe to follow; helpful when my nerves are loud."
    "Badeline: Read the recipe. It won't get shorter if you glare at it."
)
celeste_post_just=(
    "Recipe done. Easy as following the path markers."
    "Badeline: Finished cleanly. See? Instructions can help."
)
celeste_pre_build=(
    "Running the build script. The whole climb in one command; deep breath."
    "Badeline: Building everything. Don't poke the progress bar."
)
celeste_post_build=(
    "Build succeeded. Summit reached, for now."
    "Badeline: Artifacts are ready. Check them before you declare victory."
)
celeste_pre_arduino=(
    "Flashing hardware. A tiny climb on tiny hardware. Don't unplug it."
    "Badeline: Arduino time. Be gentle; those pins are fragile."
)
celeste_post_arduino=(
    "Upload done. The little light is blinking. That's a win."
    "Badeline: Board survived. You can stop holding your breath."
)

# ------------------------------------------------------------
# Chapter-specific room dialogue. These pools are used for generic commands
# while a chapter is active, so the setting colours the whole session.
# ------------------------------------------------------------
celeste_pre_chapter_1=(
    "The Forsaken City is quiet. Watch the gaps between the old buildings."
    "Badeline: Crumbling rooftops. Keep your dash ready and your eyes up."
)
celeste_post_chapter_1=(
    "Another rooftop crossed. The city feels a little less abandoned now."
    "Badeline: Old stone, new footprints. Don't stop on the edge."
)
celeste_pre_chapter_2=(
    "Old Site again. The dream is strange, but I can move through it."
    "Badeline: If the room starts lying to you, check what is real."
)
celeste_post_chapter_2=(
    "The dream shifted, and I stayed on my feet. That's something."
    "Badeline: Weird room. You handled it. Don't overthink that."
)
celeste_pre_chapter_3=(
    "Celestial Resort. The lobby looks abandoned, but someone is still trying."
    "Badeline: Oshiro's hotel has more dust than guests. Mind the clutter."
)
celeste_post_chapter_3=(
    "One more room cleaned. I hope Mr. Oshiro can see the progress."
    "Badeline: The hotel is still a mess. At least this part is handled."
)
celeste_pre_chapter_4=(
    "Golden Ridge. The wind is already pushing. Lean into it."
    "Badeline: Gusts, gaps, and bad timing. Wait for the wind, then move."
)
celeste_post_chapter_4=(
    "The wind carried us farther than I expected."
    "Badeline: You stopped fighting the gusts. See what happens when you listen?"
)
celeste_pre_chapter_5=(
    "Mirror Temple. Something is watching from the dark. Stay focused."
    "Badeline: Don't follow every reflection. Some paths are traps."
)
celeste_post_chapter_5=(
    "We made it through the temple. I can still hear the quiet down there."
    "Badeline: Creepy place. You kept your head. Good."
)
celeste_pre_chapter_6=(
    "Reflection. This part is personal, and I know it."
    "Badeline: No hiding from the hard parts now. I'll be right here."
)
celeste_post_chapter_6=(
    "I looked at what hurt instead of running from it."
    "Badeline: We faced it. That's enough for this room."
)
celeste_pre_chapter_7=(
    "The Summit. Every section brought us here. One step at a time."
    "Badeline: This is the long climb. Pace yourself and keep moving."
)
celeste_post_chapter_7=(
    "A little higher. I can see how far we've come."
    "Badeline: Don't celebrate on the ledge. Get somewhere safe first."
)
celeste_pre_chapter_8=(
    "The Core is hot and unstable. Keep your timing sharp."
    "Badeline: Heat, switches, and moving platforms. No careless dashes."
)
celeste_post_chapter_8=(
    "Through the Core. The heat is behind us for a moment."
    "Badeline: Still standing. That's the important part."
)
celeste_pre_chapter_9=(
    "Farewell. No summit to chase now. We can take this slowly."
    "Badeline: This isn't about proving anything. Just stay with me."
)
celeste_post_chapter_9=(
    "We can let the quiet stay quiet. I'm glad we made it here together."
    "Badeline: No grand speech. We kept going, and we did it together."
)
celeste_fail_generic_farewell=(
    "That was difficult. Pause for a moment; there is no need to rush back in."
    "Badeline: It's okay to stop here. We can try again when we're ready."
)

# ------------------------------------------------------------
# B-Side alternate dialogue. Missing variants intentionally fall back to A-Side.
# ------------------------------------------------------------
celeste_pre_git_b=(
    "Badeline: B-Side rules. No free checkpoint. Make the commit count."
    "This route is sharper. I'll slow down and check every change."
)
celeste_post_git_b=(
    "Badeline: Checkpoint earned the hard way. Don't waste it."
    "I made it through the harder route. I'm allowed to be proud."
)
celeste_pre_rm_b=(
    "Badeline: One bad deletion and this room is over. Read it again."
    "B-Side or not, I want to be certain before I let go."
)
celeste_post_rm_b=(
    "Badeline: Clean cut. Cold, but clean."
    "That was harder than it needed to be. I'm glad I checked twice."
)
celeste_pre_cargo_b=(
    "Badeline: Borrow checker turned the spikes up. Good. Pay attention."
    "This build feels like the steep route. One step, then the next."
)
celeste_post_cargo_b=(
    "Badeline: No warnings on B-Side. Now that's a landing."
    "I got through the hard compile. I can unclench my shoulders now."
)
celeste_fail_generic_b=(
    "Badeline: B-Side caught you. Good. Learn the pattern before trying again."
    "That room hit harder. I'll take a breath and change my approach."
)
celeste_pre_other_b=(
    "Badeline: No training wheels. Check the route and commit to the jump."
    "This version is harder. I'm scared, but I'm not turning back."
)
celeste_post_other_b=(
    "Badeline: You cleared the B-Side room. Don't expect applause. Fine. Well done."
    "That was rough. I did it anyway. I want to remember that."
)

# Message pools: even framework notices get both voices.
celeste_msg_help_title=(
    "Madeline & Badeline: terminal companion. We're both on this climb."
    "Badeline: Yes, it's both of us. No, you don't get to mute the useful one."
)
celeste_msg_confirm_prompt=(
    "Badeline: Type \"{token}\" if you are absolutely sure. No muscle-memory jumps."
    "I need you to pause and type \"{token}\" only if this is really what you mean."
)
celeste_msg_confirm_fail=(
    "Confirmation failed. Command blocked. Badeline is relieved."
    "Badeline: Good. You stopped before the bad jump. I'm not arguing."
)
celeste_msg_confirm_ok=(
    "Confirmed. I'm nervous, but we're doing this together."
    "Badeline: Fine. You checked it, you chose it. I'll watch your back."
)
celeste_msg_mode_set=(
    "Mode set to {mode}. I'll try to keep my breathing steady."
    "Badeline: {mode} mode. Try not to mistake fewer warnings for fewer hazards."
)
celeste_msg_log_on=(
    "Journal on. I'll write down the steps, even the messy ones."
    "Badeline: Logging enabled. Maybe now you'll remember what broke."
)
celeste_msg_log_off=(
    "Journal off. Climbing unrecorded for a while."
    "Badeline: Fine. No notes. Try using your memory for once."
)
celeste_msg_last_none=(
    "No command yet. The base camp is quiet."
    "Badeline: Nothing to report. Enjoy the silence while it lasts."
)
celeste_msg_reload=(
    "Reloaded. I hope the next stretch feels a little more familiar."
    "Badeline: Reload complete. Same mountain, fewer excuses."
)

# Relationship dialogue is selected by successful-command milestones.
celeste_relationship_0=(
    "Badeline: Don't get sentimental. I'm here because I have to be."
    "I know we're both here. I'm still figuring out what that means."
)
celeste_relationship_1=(
    "Badeline: I don't agree with every choice, but I can watch your back."
    "Maybe we don't have to understand each other all at once."
)
celeste_relationship_2=(
    "Badeline: You listened. I noticed. Don't make it weird."
    "We're learning how to share the climb instead of fighting over it."
)
celeste_relationship_3=(
    "Badeline: I trust you to keep going. There. I said it."
    "I don't feel like I'm climbing alone anymore. Neither of us is."
)

# ------------------------------------------------------------
# Theme hooks
# ------------------------------------------------------------

# Chapters advance every 10 successful commands, not failed attempts.
# The phrase hook runs in command substitution, so derive progress from the
# core counters instead of trying to persist state from inside this function.
_companion_theme_phrase() {
    local -i chapter_index successes relationship_stage
    local chapter line

    successes=$(( _companion_total_commands - _companion_total_failures ))
    if (( _celeste_farewell )); then
        chapter_index=9
    else
        chapter_index=$(( successes / 10 + 1 ))
        (( chapter_index < 1 )) && chapter_index=1
        (( chapter_index > 8 )) && chapter_index=8
    fi
    _celeste_chapter=$chapter_index

    if [[ "$1" == post ]] && (( ! _celeste_farewell && successes > 0 && successes <= 70 && successes % 10 == 0 )); then
        chapter="${celeste_chapters[$chapter_index]}"
        case $(( RANDOM % 4 )) in
            0) line="New chapter: $chapter. I don't know what's ahead, but I'll keep climbing." ;;
            1) line="Badeline: $chapter? Great. New terrain, new ways for you to fall. Watch your footing." ;;
            2) line="Badeline: $chapter. Stay close, and don't trust the first ledge you see." ;;
            *) line="New chapter: $chapter. I'm scared of the change. I'm going anyway." ;;
        esac
        print -r -- "$line"
        return 0
    fi

    # Occasionally let the current room colour even category-specific commands.
    if [[ "$1" == pre || "$1" == post ]] && (( RANDOM % 5 == 0 )); then
        local chapter_pool="celeste_${1}_chapter_${chapter_index}"
        local -a chapter_lines
        chapter_lines=("${(@P)chapter_pool}")
        if (( ${#chapter_lines} )); then
            print -r -- "${chapter_lines[$(( RANDOM % ${#chapter_lines} + 1 ))]}"
            return 0
        fi
    fi

    if [[ "$1" == rare && "$2" == any ]]; then
        relationship_stage=$(( successes / 20 ))
        (( relationship_stage > 3 )) && relationship_stage=3
        if (( RANDOM % 3 == 0 )); then
            local rel="celeste_relationship_${relationship_stage}"
            local -a rel_lines
            rel_lines=("${(@P)rel}")
            if (( ${#rel_lines} )); then
                print -r -- "${rel_lines[$(( RANDOM % ${#rel_lines} + 1 ))]}"
                return 0
            fi
        fi
    fi

    if (( _celeste_assist )) && [[ "$1" == fail ]]; then
        case $(( RANDOM % 4 )) in
            0) line="That attempt is over, not the climb. Take a breath and try one small change." ;;
            1) line="Badeline: Stop. Breathe. Read the error. We can solve one thing at a time." ;;
            2) line="No rush. The checkpoint is still here, and we can take another route." ;;
            *) line="Badeline: You are allowed to make this easier. Reset and try again when ready." ;;
        esac
        print -r -- "$line"
        return 0
    fi

    if [[ "$1" == post && "$2" == other ]] &&
    (( _companion_total_failures == 0 && RANDOM % 29 == 0 )); then
        if (( RANDOM % 2 )); then
            print -r -- "A golden strawberry? I'm nervous just looking at it. I think I can do this."
        else
            print -r -- "Badeline: Golden strawberry, zero deaths. Cute. Try not to choke now."
        fi
        return 0
    fi
    return 1
}

# B-Side dispatch wins only when that exact alternate array exists.
_companion_theme_pool() {
    local arr="celeste_${1}"
    local b_arr chapter_arr
    local -i successes chapter_index
    [[ "$2" == any ]] || arr+="_${2}"

    successes=$(( _companion_total_commands - _companion_total_failures ))
    if (( _celeste_farewell )); then
        _celeste_chapter=9
        if [[ "$1" == pre || "$1" == post ]]; then
            chapter_arr="celeste_${1}_chapter_9"
            (( $+parameters[$chapter_arr] )) && arr="$chapter_arr"
        elif [[ "$1" == fail && "$2" == generic ]]; then
            arr="celeste_fail_generic_farewell"
        fi
    elif [[ "$2" == other && ( "$1" == pre || "$1" == post ) ]]; then
        chapter_index=$(( successes / 10 + 1 ))
        (( chapter_index < 1 )) && chapter_index=1
        (( chapter_index > 8 )) && chapter_index=8
        _celeste_chapter=$chapter_index
        chapter_arr="celeste_${1}_chapter_${chapter_index}"
        (( $+parameters[$chapter_arr] )) && arr="$chapter_arr"
    fi

    b_arr="${arr}_b"
    if (( _celeste_bside && _celeste_bside_unlocked )); then
        if (( $+parameters[$b_arr] )); then
            arr="$b_arr"
        elif [[ "$arr" == celeste_*_chapter_* ]]; then
            # Chapter pools inherit the generic B-Side variant when present.
            b_arr="celeste_${1}_other_b"
            (( $+parameters[$b_arr] )) && arr="$b_arr"
        fi
    fi
    reply=("${(@P)arr}")
}

_celeste_save_progress() {
    command mkdir -p "${_celeste_progress_file:h}" 2>/dev/null || return 1
    print -rl -- "${_celeste_cassettes[@]}" >| "$_celeste_progress_file"
}

_companion_theme_on_load() {
    local saved_cassette
    if [[ -r "$_celeste_progress_file" ]]; then
        _celeste_cassettes=()
        while IFS= read -r saved_cassette; do
            if [[ "$saved_cassette" == <-> ]] && (( saved_cassette >= 1 && saved_cassette <= 8 )) &&
            [[ " ${_celeste_cassettes[*]} " != *" $saved_cassette "* ]]; then
                _celeste_cassettes+=("$saved_cassette")
            fi
        done < "$_celeste_progress_file"
        (( ${#_celeste_cassettes} >= 4 )) && _celeste_bside_unlocked=1
    fi
    local -i current_chapter=1 successes=$(( _companion_total_commands - _companion_total_failures ))
    (( successes >= 10 )) && current_chapter=$(( successes / 10 + 1 ))
    (( current_chapter > 8 )) && current_chapter=8
    (( _celeste_farewell )) && current_chapter=9
    _celeste_chapter=$current_chapter
}

_companion_theme_subcommand() {
    local -i total=$_companion_total_commands fails=$_companion_total_failures
    local -i berries=$(( total - fails ))
    local -i current_chapter=1 successes=$(( total - fails ))
    local cassette_index cassette_name
    (( successes >= 10 )) && current_chapter=$(( successes / 10 + 1 ))
    (( current_chapter > 8 )) && current_chapter=8
    (( _celeste_farewell )) && current_chapter=9
    _celeste_chapter=$current_chapter
    case "$1" in
        berries|strawberry)
            _companion_say "$COMPANION_COLOR_QUOTE" "I have $berries strawberries and $fails deaths in this climb."
            _companion_say "$COMPANION_COLOR_PRE" "Badeline: $berries clean clears, $fails falls. The fruit doesn't make you invincible."
            ;;
        cassette)
            if [[ "$2" == list || -z "$2" ]]; then
                local collected="${(j:, :)_celeste_cassettes}"
                [[ -n "$collected" ]] || collected="none"
                _companion_say "$COMPANION_COLOR_QUOTE" "Cassettes collected: $collected (${#_celeste_cassettes}/8)."
                if (( _celeste_bside_unlocked )); then
                    _companion_say "$COMPANION_COLOR_OK" "B-Side tracks unlocked. The harder rooms are waiting."
                else
                    _companion_say "$COMPANION_COLOR_PRE" "Badeline: Collect $(( 4 - ${#_celeste_cassettes} )) more cassette(s) to unlock B-Side dialogue."
                fi
            elif [[ "$2" == all ]]; then
                _companion_say "$COMPANION_COLOR_QUOTE" "Cassette progress: ${#_celeste_cassettes}/8 collected."
            else
                cassette_index="$2"
                if [[ "$cassette_index" == <-> ]] && (( cassette_index >= 1 && cassette_index <= 8 )); then
                    :
                else
                    cassette_index=""
                    for (( cassette_index=1; cassette_index <= 8; cassette_index++ )); do
                        [[ "${(L)celeste_chapters[$cassette_index]}" == "${(L)${2//-/ }}" ]] && break
                    done
                    (( cassette_index > 8 )) && cassette_index=""
                fi
                if [[ -z "$cassette_index" ]]; then
                    _companion_say "$COMPANION_COLOR_ERR" "Use: companion cassette <1-8|chapter-name|list>"
                    return 1
                fi
                if [[ " ${_celeste_cassettes[*]} " == *" $cassette_index "* ]]; then
                    _companion_say "$COMPANION_COLOR_PRE" "Badeline: We already have the ${celeste_chapters[$cassette_index]} cassette. Keep up."
                else
                    _celeste_cassettes+=("$cassette_index")
                    _celeste_save_progress
                    _companion_say "$COMPANION_COLOR_OK" "Cassette found: ${celeste_chapters[$cassette_index]}. The music fits this place."
                    _companion_say "$COMPANION_COLOR_PRE" "Badeline: That's ${#_celeste_cassettes}/8. Four unlock the B-Side tracks."
                    if (( ${#_celeste_cassettes} >= 4 )); then
                        _celeste_bside_unlocked=1
                        _companion_say "$COMPANION_COLOR_OK" "B-Side dialogue unlocked. You earned the harder route."
                    fi
                fi
            fi
            ;;
        breathe)
            _companion_say "$COMPANION_COLOR_OK" "In for four. Hold for four. Out for four. I'm still here."
            _companion_say "$COMPANION_COLOR_PRE" "Badeline: Again. Slower this time. I'm not letting you spiral over a terminal."
            ;;
        heart)
            _companion_say "$COMPANION_COLOR_QUOTE" "Crystal Heart: you don't have to prove anything to earn a moment of peace."
            _companion_say "$COMPANION_COLOR_PRE" "Badeline: The heart isn't a shortcut. It's a reminder of why we're climbing."
            ;;
        bird)
            _companion_say "$COMPANION_COLOR_OK" "The bird is ahead. Maybe I should stop trying to do everything alone."
            _companion_say "$COMPANION_COLOR_PRE" "Badeline: Follow the bird's hint. It knows this mountain better than you do."
            ;;
        summit)
            if (( _celeste_farewell )); then
                _companion_say "$COMPANION_COLOR_QUOTE" "We're in Farewell. $berries successful commands, $fails falls. No need to rush."
            else
                _companion_say "$COMPANION_COLOR_QUOTE" "We're in ${celeste_chapters[$_celeste_chapter]}. $berries strawberries and $fails deaths. One climb at a time."
            fi
            _companion_say "$COMPANION_COLOR_PRE" "Badeline: Chapter $_celeste_chapter of 8, plus the Farewell epilogue. $berries clears, $fails falls."
            ;;
        assist)
            if (( _celeste_assist )); then
                _celeste_assist=0
                _companion_say "$COMPANION_COLOR_OK" "Assist reminders off. I'll set my own pace for a while."
                _companion_say "$COMPANION_COLOR_PRE" "Badeline: Assist off. Don't confuse that with having to do everything the hard way."
            else
                _celeste_assist=1
                _companion_say "$COMPANION_COLOR_OK" "Assist reminders on. It's okay to make the climb gentler."
                _companion_say "$COMPANION_COLOR_PRE" "Badeline: Assist on. Taking help is not cheating. Don't make me repeat that."
            fi
            ;;
        bside)
            if (( ! _celeste_bside_unlocked )); then
                _companion_say "$COMPANION_COLOR_PRE" "Badeline: B-Side is locked. Find four cassettes first (${#_celeste_cassettes}/4)."
            elif (( _celeste_bside )); then
                _celeste_bside=0
                _companion_say "$COMPANION_COLOR_OK" "Back to the A-Side. I'll keep the lessons from the harder route."
                _companion_say "$COMPANION_COLOR_PRE" "Badeline: A-Side again. Fine. The mountain is still the mountain."
            else
                _celeste_bside=1
                _companion_say "$COMPANION_COLOR_PRE" "Badeline: B-Side. No soft landings. Let's see what you learned."
                _companion_say "$COMPANION_COLOR_OK" "B-Side it is. I'm bracing myself, but I'm going with you."
            fi
            ;;
        farewell)
            if (( _celeste_farewell )); then
                _celeste_farewell=0
                _companion_say "$COMPANION_COLOR_OK" "Back to the main climb. We can return to the quiet whenever we need."
                _companion_say "$COMPANION_COLOR_PRE" "Badeline: Farewell mode off. The mountain chapters are still here."
            else
                _celeste_farewell=1
                _celeste_chapter=9
                _companion_say "$COMPANION_COLOR_QUOTE" "Farewell. No more proving ourselves. Let's take this last stretch together."
                _companion_say "$COMPANION_COLOR_PRE" "Badeline: I'll stay. Not because you need me to. Because I want to."
            fi
            ;;
        *) return 1 ;;
    esac
    return 0
}

_companion_theme_help() {
    command cat <<'EOF'
  berries       Strawberry and death count (alias: strawberry)
  strawberry    Strawberry and death count
  summit        Current chapter and strawberry/death report
  breathe       Take a moment; both climbers will make you do it
  heart         A Crystal Heart reminder from both climbers
  bird          A hint from the bird
  cassette      Show or collect a chapter cassette (1-8 or chapter name)
  bside         Toggle B-Side dialogue after collecting four cassettes
  farewell      Toggle the quiet Farewell epilogue chapter
  assist        Toggle gentler failure dialogue and reminders

  Chapters advance every 10 successful commands. Madeline and Badeline's
  dialogue gradually changes with progress. The strawberry/death HUD is
  rendered by Oh My Posh via set_poshcontext in .zshrc.
EOF
}
