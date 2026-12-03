## MODIFIED Requirements

### Requirement: Show activity during development turns
Harpy SHALL show a waiting indicator after submitting a turn from the
composer with a supported development profile. It SHALL clear the indicator
on the first reply or when the turn terminates. Provider failures SHALL appear
in the conversation.

#### Scenario: A delayed development reply
- **WHEN** a submitted turn has yet to produce a reply
- **THEN** the composer displays the submitted text and a waiting indicator
- **AND** the indicator clears when the reply appears

#### Scenario: A provider rejects a turn
- **WHEN** a provider sends an error or exits before producing a reply
- **THEN** Harpy displays the failure in the conversation and clears the waiting indicator

## ADDED Requirements

### Requirement: Start a development turn from a board card
Harpy SHALL let the user link a Markdown specification within the project
to a board card. A card turn SHALL use the committed specification from
the candidate checkout and record the outcome on the card. The user SHALL
control the card stage.

#### Scenario: Run a card with a committed specification
- **WHEN** the user starts a linked card with a selected agent
- **THEN** Harpy starts a fresh turn and includes the committed specification
- **AND** the resulting outcome appears on the card

### Requirement: Distinguish terminal categories and states
Harpy SHALL distinguish file types, Git changes, board stages, and feedback
with semantic colors when terminal color is enabled. Labels and markers
SHALL remain visible with `NO_COLOR`.

#### Scenario: Use the workspace with color disabled
- **WHEN** the user starts Harpy with `NO_COLOR`
- **THEN** Git statuses, task stages, and selection remain legible through text


### Requirement: Provide Harpy framework context to development profiles
Harpy SHALL include framework workflow instructions and bounded candidate
metadata when it sends a turn. The Codex profile SHALL have access to the
local Harpy development tools for the candidate checkout.

#### Scenario: Ask how to start developing a project
- **WHEN** the user submits a question to a supported development profile
- **THEN** Harpy includes guidance on its project commands, framework conventions, and candidate review
- **AND** the supplied metadata describes the committed candidate rather than another checkout
