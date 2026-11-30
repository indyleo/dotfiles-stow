# ============================================================
# companion_term theme: celeste
# Madeline and the voice in her head, Badeline, climbing your terminal.
# All dialogue is original; mountain-climbing metaphors, no game quotes.
#
# Voice guide: pre-command lines are Badeline (blunt, protective);
# success lines are Madeline (anxious, determined, kind).
# The framework has a single prefix, so the speaker is named in the line
# where it matters.
#
# Drop-in: works from ~/.config/companion_term/themes/celeste.zsh too.
# Pool style: arrays are celeste_<kind>_<name> (celeste_<kind> for "any");
# the pool function at the bottom maps lookups onto them.
# NOTE: sourced inside a function: plain assignments only.
# ============================================================

COMPANION_THEME_NAME="celeste"
COMPANION_PREFIX="Madeline"
COMPANION_COLOR_PRE="1;35"      # Badeline purple
COMPANION_COLOR_OK="1;36"       # Celeste sky blue
COMPANION_COLOR_ERR="1;31"      # Madeline's hair
COMPANION_COLOR_QUOTE="1;33"    # strawberry/golden
COMPANION_COLOR_VERBOSE="2"

# ------------------------------------------------------------
# Generic lines
# ------------------------------------------------------------

celeste_pre_other=(
    "Badeline says go. I'm choosing to believe she means it kindly."
    "One screen at a time. This is the next screen."
    "Badeline: Stop hovering. Press enter. Oh, you did."
    "Deep breath. Run it."
    "Badeline thinks you'll hesitate. Prove her wrong."
    "No checkpoint behind this one. Be careful. Be bold. Both."
    "Starting climb. Please keep your hands off the walls."
    "You've done harder. Probably. Let me check my notes. Yes."
)

celeste_post_other=(
    "Made it. Badeline is pretending not to be impressed."
    "Clean run. Take a second before the next one."
    "That's a checkpoint. You can breathe now."
    "Okay. Okay! That worked."
    "Cleared. No dashes wasted."
    "Another screen done. The summit is still up there, but so are you."
    "Badeline admits that was fine. Do not make a big deal of it."
    "Safe on the ledge. Nice work."
)

# ------------------------------------------------------------
# Failures (by exit status)
# ------------------------------------------------------------

celeste_fail_generic=(
    "That was a fall. Respawn, adjust, go again."
    "Badeline: Told you. Not meanly. Okay, a little meanly."
    "You didn't fail, you found a spike. Now you know where it is."
    "One more try. There is always one more try."
    "The error is information. Annoying information, but information."
    "Badeline: Wrong jump. Right idea. Try again."
    "Missed the dash. It happens to everyone on this mountain."
    "Deaths are just rehearsals. Read the message and go again."
)

celeste_fail_notfound=(
    "That command isn't on this mountain. Check the map."
    "Nobody's heard of it. Maybe a typo? Badeline bets typo."
    "No such path. We took a wrong turn."
    "Not found. Climbers get lost sometimes; that's what the map is for."
)

celeste_fail_interrupt=(
    "Stopped mid-climb. That's allowed. Resting is part of it."
    "Badeline: Quitting? No. Pausing. Say pausing."
    "Cancelled. We can come back to it. The mountain isn't going anywhere."
)

celeste_fail_perm=(
    "A locked door. Doors are just puzzles that haven't been solved yet."
    "Permission denied. Badeline says sudo. I say ask nicely first."
    "That ledge is off limits to us. For now."
)

celeste_fail_kill=(
    "Something knocked us off the wall. Not your fault. Probably."
    "The process was killed. Out of memory or out of luck. Respawning."
    "Gone mid-air. Badeline wants a word with whatever did that."
)

celeste_fail_segfault=(
    "Segfault. We touched memory that wasn't ours, and the wall bit back."
    "A hard crash. Check your pointers; the ground wasn't where you thought."
    "Core dumped. That's one for the death counter."
)

# ------------------------------------------------------------
# Streaks, rare remarks, danger
# ------------------------------------------------------------

celeste_streak_ok=(
    "Flow state. Don't think about it too hard or it'll go away."
    "An unbroken run. Badeline is, reluctantly, rooting for you."
    "This is the good part of the climb. Enjoy it."
)

celeste_streak_fail=(
    "Rough stretch. Take a breath; the next jump is easier than it looks."
    "Badeline wants you to quit for a minute. Honestly, maybe have some water."
    "This is the hard room. Everybody has one. Read the error slowly."
)

celeste_rare=(
    "Sometimes I talk to the part of me that doubts everything. We're getting along."
    "I'm not afraid of the summit. I'm afraid of how much I want it."
    "Strawberries are optional. I take them anyway."
    "The view from up here is worth every fall. Mostly."
    "Badeline and I made a deal. We both get to be tired sometimes."
    "You don't have to be fearless. Just keep moving."
    "I used to think I had to leave the doubts behind. Turns out they climb too."
    "Wind is picking up. Good. It means we're high enough to feel it."
)

celeste_danger=(
    "Badeline: This one cannot be undone. For once I'm the cautious one."
    "No checkpoint before this. If it goes wrong, it stays wrong."
    "That command could take the whole mountain with it. Confirm."
    "Stop. Breathe. Is this really the jump you want to make?"
    "Madeline's rule: look before you dash. Please look."
)

# ------------------------------------------------------------
# Category lines: before (Badeline) / after (Madeline)
# ------------------------------------------------------------

celeste_pre_sudo=(
    "Climbing with ropes off. Badeline approves; I'm nervous."
    "Root. A lot of power for one mountain."
    "Admin mode. Don't dash into anything you can't take back."
)
celeste_post_sudo=(
    "Root actions done. Everything's still standing."
    "Back to normal permissions. That felt like a high-altitude detour."
)

celeste_pre_git=(
    "Version control. Checkpoints for the things you did and also did wrong."
    "Another commit? Badeline bets the message is 'fix'."
    "Pushing up the mountain, one commit at a time."
)
celeste_post_git=(
    "History updated. We can always return to this checkpoint."
    "Git done. The summit log has one more entry."
)

celeste_pre_rm=(
    "Deleting. No respawn for what goes missing. Be sure."
    "Badeline says do it. Madeline says check the path first. Both are right."
    "Clearing the trail. Don't remove the safe ledge you're standing on."
)
celeste_post_rm=(
    "Removed. No going back, so don't look back."
    "Gone. Lighter pack, anyway."
)

celeste_pre_cd=(
    "Moving to a new area. Keep an eye on the terrain."
    "New directory. Remember where the last checkpoint was."
    "Off to another room. Please don't get lost; Badeline won't fetch you."
)
celeste_post_cd=(
    "New room. Same climber."
    "You've arrived. Take a second to look around."
)

celeste_pre_package=(
    "Packing more gear. Badeline asks if you need all of it."
    "Dependencies: the weight in your pack you forgot you agreed to carry."
    "Installing. It'll be a short wait. Probably longer than that."
)
celeste_post_package=(
    "Gear packed. Now remember where you put it."
    "Installed. The pack is heavier, but so are your options."
)

celeste_pre_aur=(
    "The AUR: climbing gear made by strangers. Read the PKGBUILD. Please."
    "Badeline: You didn't read it, did you. Of course you didn't."
    "Building from user packages. Trust, but double-check the rope."
)
celeste_post_aur=(
    "Package built. We'll find out together if it holds weight."
    "AUR done. A stranger made this; hope they tied the knots right."
)

celeste_pre_web=(
    "Starting a dev server. The wind's picking up on this one."
    "Web dev: so many tiny platforms, so many things that could shift."
    "Spinning up localhost. A world for one climber."
)
celeste_post_web=(
    "It built. Even the CSS held together, which feels like luck."
    "Web task cleared. Let's not look in the console yet."
)

celeste_pre_python=(
    "Python. A smooth path, until the indentation changes."
    "Running a script. Badeline isn't sure you activated the venv."
)
celeste_post_python=(
    "Script done, no traceback. Suspicious, but nice."
    "Python finished. Calm ground for once."
)

celeste_pre_c=(
    "C. Every pointer is a ledge you're trusting with your weight."
    "Compiling. Manual memory management is climbing without a harness."
    "The compiler will have opinions. Listen to them."
)
celeste_post_c=(
    "Compiled. No segfault yet. Don't test the ledge too hard."
    "It linked! Let's not tempt fate."
)

celeste_pre_zig=(
    "Zig. Fewer hidden hazards, more visible ones. That's honest at least."
    "Comptime: planning the route before you climb."
)
celeste_post_zig=(
    "Zig built. Nothing was hiding from us."
    "Done. A tidy route, a tidy binary."
)

celeste_pre_lua=(
    "Lua. Small, light, and counted from one. Like packing carefully."
    "Tables everywhere. A nice minimal toolkit for a long climb."
)
celeste_post_lua=(
    "Lua finished. A tiny language, a tidy summit."
    "Done. Nothing returned nil. That's a good sign."
)

celeste_pre_go=(
    "Go. A flat trail with a very quick pace. Mind the error handling."
    "if err != nil. You'll be seeing that a lot on this path."
)
celeste_post_go=(
    "Go build done. Fast. Almost too fast."
    "One static binary. Easy to carry."
)

celeste_pre_cargo=(
    "Rust. The borrow checker is like a belayer: strict, but it keeps you alive."
    "Cargo build. Patience: the compiler is thorough."
)
celeste_post_cargo=(
    "Compiled. The borrow checker let us through. Thank it."
    "Cargo finished. No warnings. That felt earned."
)

celeste_pre_shell=(
    "Shell script. Quote your variables; one missing quote and you slip."
    "Sourcing. Badeline wonders if you trust yourself. I'm trying to."
)
celeste_post_shell=(
    "Script complete. Whatever it did, it didn't fall off the wall."
    "Sourced. The environment has shifted slightly. Be aware."
)

celeste_pre_quickshell=(
    "Reloading the bar again. Badeline says you'll do it five more times."
    "QML. Tuning the little things that make the mountain home."
)
celeste_post_quickshell=(
    "Bar reloaded. It looks nice. Yes, still tweakable."
    "Done. A pixel moved. It was an important pixel."
)

celeste_pre_make=(
    "Make. An old trail with a lot of tabs on it."
    "Targets and prerequisites. A route with its steps spelled out."
)
celeste_post_make=(
    "Make finished. Every target reached."
    "Build complete. The old path still works."
)

celeste_pre_just=(
    "Just. A recipe to follow; helpful when your nerves are loud."
    "Running a recipe. Someone left clear directions."
)
celeste_post_just=(
    "Recipe done. Easy as following the path markers."
    "Finished. Clean and simple."
)

celeste_pre_build=(
    "Running the build script. The whole climb in one command; deep breath."
    "Building everything. Badeline suggests you not watch the progress bar."
)
celeste_post_build=(
    "Build succeeded. Summit reached, for now."
    "Artifacts ready. That was a big climb."
)

celeste_pre_arduino=(
    "Flashing hardware. A tiny climb on tiny hardware. Don't unplug it."
    "Arduino time. Be gentle; those pins are fragile."
)
celeste_post_arduino=(
    "Upload done. The little light is blinking. That's a win."
    "Flashed. The board survived us. Good enough for me."
)

# ------------------------------------------------------------
# One-liners around core features ({mode} filled in by the core)
# ------------------------------------------------------------

celeste_msg_help_title=("Madeline & Badeline: terminal companion")
celeste_msg_confirm_fail=("Confirmation failed. Command blocked. Badeline is relieved.")
celeste_msg_confirm_ok=("Confirmed. Okay. Going for it, together.")
celeste_msg_mode_set=("Mode set to {mode}. Pace yourself; it's a long mountain.")
celeste_msg_log_on=("Journal on. Every step is now in the climber's log.")
celeste_msg_log_off=("Journal off. Climbing unrecorded.")
celeste_msg_last_none=("No command yet. The base camp is quiet.")

# ------------------------------------------------------------
# Theme hooks
# ------------------------------------------------------------

# Maps <kind> <name> onto the arrays above:
#   celeste_<kind>_<name>   (celeste_<kind> when name is "any")
_companion_theme_pool() {
    local arr="celeste_${1}"
    [[ "$2" == any ]] || arr+="_${2}"
    reply=("${(@P)arr}")
}

# Theme-only subcommands. Reads two core counters, which are stable but
# internal: _companion_total_commands / _companion_total_failures.
_companion_theme_subcommand() {
    case "$1" in
        berries)
            local -i total=$_companion_total_commands fails=$_companion_total_failures
            _companion_say "$COMPANION_COLOR_QUOTE" \
                "Strawberries: $(( total - fails )) · Deaths: $fails"
            ;;
        breathe)
            _companion_say "$COMPANION_COLOR_OK" \
                "In for four. Hold for four. Out for four. You've got this."
            ;;
        *) return 1 ;;
    esac
}

_companion_theme_help() {
    command cat <<'EOF'
  berries       Strawberries (successes) and deaths (failures) this session
  breathe       Take a moment
EOF
}
