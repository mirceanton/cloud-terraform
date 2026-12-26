mock_provider "onepassword" {
  mock_data "onepassword_vault" {
    defaults = { uuid = "vault-uuid" }
  }
}

run "stores_a_plain_login" {
  variables {
    credentials = {
      app = {
        username    = "app-user"
        password    = "app-secret"
        onepassword = { vault = "some-vault", item = "App Login" }
      }
    }
  }

  assert {
    condition     = data.onepassword_vault.this["some-vault"].name == "some-vault"
    error_message = "The vault must be looked up by name."
  }
  assert {
    condition     = onepassword_item.this["app"].vault == "vault-uuid"
    error_message = "The item must go to the vault that was looked up."
  }
  assert {
    condition     = onepassword_item.this["app"].title == "App Login"
    error_message = "The item title must be the requested one."
  }
  assert {
    condition     = onepassword_item.this["app"].category == "login"
    error_message = "Items must be logins."
  }
  assert {
    condition     = onepassword_item.this["app"].username == "app-user" && onepassword_item.this["app"].password == "app-secret"
    error_message = "The item must hold the issued username and secret."
  }
  assert {
    condition     = onepassword_item.this["app"].note_value == "This item is managed by github.com/mirceanton/cloud-terraform. Do not edit it manually."
    error_message = "The item must carry the managed-by note."
  }
  assert {
    condition     = onepassword_item.this["app"].url == null && length(onepassword_item.this["app"].section) == 0
    error_message = "No url or section may be set unless it was asked for."
  }
}

run "stores_url_and_extra_fields" {
  variables {
    credentials = {
      app = {
        username = "app-user"
        password = "app-secret"
        url      = "https://app.example.com"
        section = {
          label = "Extra"
          fields = [
            { label = "plain", value = "one" },
            { label = "hidden", type = "CONCEALED", value = "two" },
          ]
        }
        onepassword = { vault = "some-vault", item = "App Login" }
      }
    }
  }

  assert {
    condition     = onepassword_item.this["app"].url == "https://app.example.com"
    error_message = "The url must be stored."
  }
  assert {
    condition     = onepassword_item.this["app"].section[*].label == tolist(["Extra"])
    error_message = "There must be exactly the requested section."
  }
  assert {
    condition = [
      for f in onepassword_item.this["app"].section[0].field : "${f.label}/${f.type}/${nonsensitive(f.value)}"
    ] == ["plain/STRING/one", "hidden/CONCEALED/two"]
    error_message = "Fields must keep their order, type and value."
  }
}

run "skips_credentials_without_a_target" {
  variables {
    credentials = {
      stored = {
        username    = "a"
        password    = "b"
        onepassword = { vault = "some-vault", item = "Stored" }
      }
      skipped = {
        username = "c"
        password = "d"
      }
    }
  }

  assert {
    condition     = keys(onepassword_item.this) == ["stored"] && keys(output.items) == ["stored"]
    error_message = "A credential without a 1Password target must not create an item."
  }
  assert {
    condition     = keys(data.onepassword_vault.this) == ["some-vault"]
    error_message = "Only vaults that are used may be looked up."
  }
}

run "updates_the_item_when_the_secret_rotates" {
  variables {
    previous_item = run.skips_credentials_without_a_target.items["stored"]
    credentials = {
      stored = {
        username    = "a2"
        password    = "rotated"
        onepassword = { vault = "some-vault", item = "Stored" }
      }
    }
  }

  assert {
    condition     = onepassword_item.this["stored"].username == "a2" && onepassword_item.this["stored"].password == "rotated"
    error_message = "A new secret must be handed off."
  }
  assert {
    condition     = output.items["stored"] == var.previous_item
    error_message = "Rotation must update the existing item, not replace it."
  }
}
