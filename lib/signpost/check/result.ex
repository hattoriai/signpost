defmodule Signpost.Check.Result do
  @moduledoc "The result of one rule of `Signpost.Check`."

  @enforce_keys [:rule, :status, :detail]
  defstruct [:rule, :status, :detail, :fix]

  @type t :: %__MODULE__{
          rule: atom(),
          status: :pass | :warn | :fail | :skip,
          detail: String.t(),
          fix: String.t() | nil
        }
end
