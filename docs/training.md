# Training a model that hears across the room

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/training-dark.svg">
  <img alt="Shipped 9 October 2026: Ozen's own speech model hears better from across a room and through noise, and the models will keep improving over time. It was trained on 265,000 hand-checked Hebrew clips heard through 60,000 simulated rooms; a new version ships only when it beats the current one on a fixed exam; $1.99 an hour on a rented RTX PRO 6000, paid from donated GPU credit." src="assets/training-light.svg" width="100%">
</picture>

Ozen's own version of the speech model, trained to hear better from
across a room and through household noise, shipped on 9 October 2026 and
is the recommended model: on 700 test sentences heard across a room, in
household noise or beside a TV it gets 20.1% of words wrong, against 23.1%
for ivrit.ai's Turbo it was trained from, and clean speech is level (13.3%
against 13.1%). The models will keep improving over time. Each new version
sits the same fixed listening exam and replaces the current one only when
it does better. Training ran on a rented RTX PRO 6000 at $1.99 an hour,
paid from free GPU credit GarageFarm gave the project. The scripts are in
[`training/`](../training/README.md).
