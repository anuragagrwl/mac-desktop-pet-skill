# Pose Prompt Templates

Replace `<PET_DESCRIPTION>` with the exact visual traits from the user's pet photo (species/breed, coat colors, exact markings, ear shape, eye color, nose, tail, proportions) and `<REF_SHEET>` / `<SIT_RAW>` / `<WALK1_RAW>` with the generated file paths.

Always keep:
- **Canvas:** 1:1 square, highest resolution (`1024 × 1024`)
- **Scale & framing:** Whole pet completely visible, centered (~65% of canvas), generous empty margin on all 4 sides
- **Background:** Flat, uniform solid chroma-key bright green (`#00FF00`) — NO shadow, NO floor, NO text, NO border, NO green spill
- **Facing:** Facing right at a charming three-quarter angle (the app mirrors horizontally when facing left)

---

## Step 1 — Canonical 3-Pose Reference Sheet (on `#FFFFFF` white)
> Use the user's pet photo at `<USER_PHOTO>` as the exact character reference. Recreate this exact pet (<PET_DESCRIPTION>) in a soft, luminous painterly 3D-storybook illustration style (big expressive head, small connected body, large glossy eyes set low and wide, soft fur texture, ZERO harsh outlines, ZERO flat clip art).
>
> Generate a horizontal 16:9 character sheet on a pure solid white (`#FFFFFF`) background with NO text, NO labels, NO borders, and NO floor shadows. Show three clearly separated poses left to right with generous white space between them:
> 1. **Left — Sitting:** Front three-quarter view facing slightly right, sitting neatly with cheerful expression.
> 2. **Center — Walking:** Side three-quarter view facing right, happy mid-stride.
> 3. **Right — Sleeping:** Curled up / sprawled peacefully asleep facing slightly right with eyes gently closed.

---

## Core Poses (1–10)

### 1. `01_sit` (Base Sitting Pose)
> Use `<REF_SHEET>` as the exact character reference. Keep the exact same face, markings, fur, colors, proportions, lighting, and soft painterly style. Do NOT redesign the pet.
> Generate a SINGLE 1:1 square highest-resolution image of Pose 1 (`sit`): sitting neatly facing three-quarter right, large glossy eyes OPEN, MOUTH CLOSED in a gentle sweet smile (no tongue). Centered (~65% height) with generous margins on a flat, uniform solid `#00FF00` chroma-key green background. No shadow, floor, text, border, or green spill.

### 2. `02_sit_blink` *(Edit of `01_sit`)*
> Edit the EXACT image at `<SIT_RAW>`: keep EVERYTHING pixel-for-pixel identical (position, scale, body, paws, tail, ears, mouth, fur strands, lighting, `#00FF00` background). ONLY close both eyes gently into soft, relaxed downward-curved dark eyelids (a natural blink).

### 3. `03_sit_happy` *(Edit of `01_sit`)*
> Edit the EXACT image at `<SIT_RAW>`: keep body, paws, tail, ears, head position, scale, lighting, and `#00FF00` background IDENTICAL. ONLY change the facial expression to joyful happy squinting crescent eyes (`^ ^`), open smiling mouth, and a cute pink tongue peeking out.

### 4. `04_sit_yawn` *(Edit of `01_sit`)*
> Edit the EXACT image at `<SIT_RAW>`: keep body, paws, tail, ears, head position, scale, lighting, and `#00FF00` background IDENTICAL. ONLY change the facial expression to eyes sleepily shut and mouth wide open in a big adorable sleepy yawn.

### 5. `05_walk_1` (Base Walk Pose)
> Use BOTH `<SIT_RAW>` and `<REF_SHEET>` (center walking pose) as exact character, style, and scale references. Generate a SINGLE 1:1 square image walking right at a three-quarter side angle with a gentle happy smile. Leg positions: NEAR front leg reaching forward, NEAR back leg pushing back, far legs naturally opposing. Same character scale as `01_sit`, centered with generous margins on flat solid `#00FF00` green. No shadow, floor, text, border, or green spill.

### 6. `06_walk_2` *(Edit of `05_walk_1`)*
> Edit the EXACT image at `<WALK1_RAW>`: keep head, face, ears, expression, body, fur markings, tail, position, scale, lighting, and `#00FF00` background IDENTICAL. ONLY change the legs into the mid-stride passing pose: near front paw planted straight down, far front paw lifted slightly under the chest, hind legs passing neatly under the body.

### 7. `07_walk_3` *(Edit of `05_walk_1`)*
> Edit the EXACT image at `<WALK1_RAW>`: keep head, face, ears, expression, body, fur markings, tail, position, scale, lighting, and `#00FF00` background IDENTICAL. ONLY swap the legs to the opposite stride phase: far front leg reaching forward, near front leg pushing back, near back leg reaching forward, far back leg pushing back.

### 8. `08_lie`
> Use `<SIT_RAW>` and `<REF_SHEET>` as exact character and scale references. Generate a SINGLE 1:1 square image lying down awake on its tummy facing three-quarter right: CHIN UP, head lifted comfortably, glossy EYES OPEN with a gentle closed-mouth smile, front paws stretched neatly forward, hind legs tucked relaxed behind. Flat solid `#00FF00` green background, no shadow or floor.

### 9. `09_sleep`
> Use `<SIT_RAW>` and `<REF_SHEET>` (right sleeping pose) as exact references. Generate a SINGLE 1:1 square image sprawled peacefully asleep on its tummy facing three-quarter right, chin resting between front paws, eyes gently closed, tail curled behind. Flat solid `#00FF00` green background, no shadow or floor.

### 10. `10_held`
> Use `<SIT_RAW>` and `<REF_SHEET>` as exact references. Generate a SINGLE 1:1 square image dangling in mid-air as if gently picked up (NO human hands visible!), facing three-quarter right, body stretched slightly downward with gravity, all four legs hanging loose and limp below, wide glossy surprised/curious eyes and tiny closed mouth. Flat solid `#00FF00` green background, no hands or shadow.

---

## Dig & Trick Poses (11–14)

### 11. `grab_dig` (also aliased as `trick_bow`)
> Use `<SIT_RAW>` and `<WALK1_RAW>` as exact references. Facing right in a three-quarter side view, playfully crouched low in front with head tilted down looking intently ahead, one front paw actively pawing/digging forward, hindquarters and tail raised enthusiastically up behind. Flat solid `#00FF00` green background, no dirt or shadow.

### 12. `trick_paw` *(Edit of `01_sit`)*
> Edit `<SIT_RAW>`: keep the exact same sitting pet, scale, lighting, and `#00FF00` background, raising its right front paw politely up in front of its chest as if offering to shake hands, with a happy smiling face.

### 13. `trick_beg`
> Use `<SIT_RAW>` as exact reference: sitting up tall and balancing adorably on its hind legs facing three-quarter right, with BOTH front paws tucked cutely in front of its chest ("sit pretty / beg"), sparkling hopeful eyes and gentle smile. Flat solid `#00FF00` green background, no shadow.

### 14. `trick_play_dead`
> Use `<SIT_RAW>` as exact reference: lying playfully belly-up on its back with all four paws curled adorably in the air (showing cute paw pads), eyes squeezed gently shut and a tiny playful pink tongue tip peeking out. Flat solid `#00FF00` green background, no shadow.
