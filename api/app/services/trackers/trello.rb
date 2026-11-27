# Trello with an API key (`username`) and a token; tasks are the open cards the
# user is a member of, on open boards.
class Trackers::Trello < Trackers::Client
  DEFAULT_URL = "https://api.trello.com".freeze
  REQUIRES_USERNAME = true

  def account
    get("/1/members/me", fields: "fullName")["fullName"]
  end

  def tasks
    boards = get("/1/members/me/boards", filter: "open", fields: "name", lists: "open")
    board_names = boards.to_h { |b| [ b["id"], b["name"] ] }
    list_names = boards.flat_map { |b| b.fetch("lists", []) }.to_h { |l| [ l["id"], l["name"] ] }

    cards = get("/1/members/me/cards", filter: "open", fields: "name,idShort,idBoard,idList,shortUrl,dateLastActivity")
    cards.select { |c| board_names.key?(c["idBoard"]) }
      .sort_by { |c| c["dateLastActivity"].to_s }.reverse.first(LIMIT)
      .map do |c|
        task(id: c["id"], key: "##{c["idShort"]}", title: c["name"], status: list_names[c["idList"]],
          project: board_names[c["idBoard"]], project_id: c["idBoard"], url: c["shortUrl"], updated_at: c["dateLastActivity"])
      end
  end

  # The open boards.
  def projects
    boards = get("/1/members/me/boards", filter: "open", fields: "name")
    sorted(boards.first(LIMIT).map { |b| project(id: b["id"], name: b["name"]) })
  end

  private
    # Keeps the key and token out of the URL.
    def auth_headers
      { "Authorization" => %(OAuth oauth_consumer_key="#{@username}", oauth_token="#{@token}") }
    end
end
