# The random and time providers are real, they need neither credentials nor network. Runs can only compare values
# through outputs and the passwords are not one, so rotation itself is not covered here.
mock_provider "migadu" {}
mock_provider "onepassword" {}

variables {
  domain_name             = "example.com"
  password_recovery_email = "recovery@example.com"
  mailboxes = {
    "some.bot" = {
      name             = "Some Bot"
      managed_password = { rotation_days = 90, onepassword = { vault = "some-vault", item = "Some - SMTP" } }
    }
    "other" = { name = "Other" }
  }
}

run "issues_passwords" {
  assert {
    condition     = keys(module.onepassword.items) == ["other", "some.bot"]
    error_message = "Every managed password must be handed off."
  }
  assert {
    condition     = migadu_mailbox.mailbox["some.bot"].password == random_password.mailbox["some.bot"].result
    error_message = "The mailbox must use the issued password."
  }
  assert {
    condition     = time_rotating.mailbox_password["some.bot"].rotation_days == 90 && time_rotating.mailbox_password["other"].rotation_days == 30
    error_message = "Passwords must rotate on their own interval, or every 30 days."
  }
}
