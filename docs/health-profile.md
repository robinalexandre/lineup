# Your health profile

| | |
|---|---|
| **What it does** | Keeps what you say about yourself (weight, height, year of birth, sex, usual activity, goal) and the day's calories and protein you aim for. The food journal is measured against your figures, not general ones. |
| **What you need** | The hub for the Lineup app ([hub.md](hub.md)): `HUB_ENABLED=true` and `PUBLIC_URL`. Every field is optional. |
| **Settings** | None to turn it on. `MEALS_KCAL_TARGET`, `MEALS_PROTEIN_TARGET_G`, `MEALS_GOAL` and `BODY_MEASUREMENTS_UNASKED` hold until you say otherwise in the app ([settings.md](settings.md#food-journal)). |
| **Check it works** | `GET /hub/v1/about` lists `health_profile`; `PUT /hub/v1/health-profile` with a target changes the next `GET /hub/v1/meals`. In the app: Personal, then Health, then My profile. |
| **Verified** | The test suite only, against a simulated app; the formulas against figures worked out by hand. |

## In the app

Personal has a **Health** section with everything about your body: the food journal, the
recipes, sport, activity and goals, and **My profile**, where you fill in the above. On
iPhone it is one row that opens on today against your targets; on the Mac and the web it is
a group of the sidebar. My profile needs a server from 1.23.0; the rest shows with an older
one too.

## Your targets

Each target (calories, protein) comes from the first of these that has one:

1. what you chose in your profile;
2. the server's settings;
3. nothing. The food journal then shows what you ate without a target, and neither the
   assistant nor the day's advice judges you against a figure nobody chose.

An app older than 1.23.0 can't show a day without a target: it still draws the general
2,000 to 2,500 kcal and 60 to 100 g of protein.

## What is suggested

With your weight, height, year of birth and usual activity, the profile suggests a range of
calories; with your weight alone, a range of protein. Nothing suggested is applied until you
accept it.

- **Calories**: the energy your body uses at rest (the Mifflin-St Jeor formula), times 1.2
  to 1.725 for your usual activity; 15% less to lose weight, 10% more to gain muscle. Without
  your sex, the middle of the formula's two versions is used.
- **Protein**: 1.2 to 1.6 g per kg to keep your weight, 1.6 to 2.0 to lose, 1.6 to 2.2 to gain
  muscle.
- **Held back**: nothing is suggested under 18; losing weight is never suggested when your
  weight is already low for your height; and never less than 1,200 kcal a day for a woman,
  1,500 otherwise.

It is an estimate for a healthy adult, not medical advice. Pregnant, breastfeeding, ill or
with a history of eating disorders, ask a doctor or a dietitian and enter their figures.

## Your weight

A scale ([health.md](health.md)) or Apple Health ([apple-health.md](apple-health.md)) gives it
when one read it in the last 90 days; otherwise the weight you typed is used, for the
suggestions and for a weight goal ([goals.md](goals.md)).

You also choose whether the assistant may bring up your weight without you asking.

## Privacy

The profile is one file on your server, `health-profile.json` in `DATA_DIR`, that only the
agent's user can read. Your figures are never logged. The model that estimates your meals
receives your targets and your goal, never your weight, height, year of birth or sex from this
profile.
