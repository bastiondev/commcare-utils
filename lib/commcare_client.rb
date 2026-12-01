require 'net/http'
require 'json'

class CommcareClient

  # Raised when CommCare returns a non-success status, an empty body, or a
  # body that isn't valid JSON.
  class ResponseError < StandardError
    attr_reader :status

    def initialize(message, status: nil)
      super(message)
      @status = status
    end
  end

  def initialize(username, api_key, project_name)
    @username = username
    @api_key = api_key
    @project_name = project_name
  end

  def get_case(case_id)
    execute_get("https://www.commcarehq.org/a/#{@project_name}/api/case/v1/#{case_id}/")
  end

  def get_user(user_id)
    execute_get("https://www.commcarehq.org/a/#{@project_name}/api/user/v1/#{user_id}/")
  end

  def get_location(location_id)
    execute_get("https://www.commcarehq.org/a/#{@project_name}/api/location/v1/#{location_id}/")
  end

  private

  def execute_get(url)
    uri = URI.parse(url)
    response = Net::HTTP.get_response(uri, { 'Authorization' => "ApiKey #{@username}:#{@api_key}" })
    status = response.code.to_i
    body = response.body.to_s

    unless response.is_a?(Net::HTTPSuccess)
      raise ResponseError.new("CommCare GET #{uri.path} returned HTTP #{status} #{response.message}#{describe_body(response, body)}", status: status)
    end

    if body.strip.empty?
      raise ResponseError.new("CommCare GET #{uri.path} returned HTTP #{status} with an empty body (expected JSON)", status: status)
    end

    begin
      JSON.parse(body)
    rescue JSON::ParserError => e
      raise ResponseError.new("CommCare GET #{uri.path} returned HTTP #{status} with invalid JSON (#{e.message})#{describe_body(response, body)}", status: status)
    end
  end

  # Summarise the response body for error messages. Only include a snippet for
  # non-JSON bodies (e.g. HTML error pages), since JSON bodies may contain case data.
  def describe_body(response, body)
    return " (empty body)" if body.strip.empty?
    content_type = response['Content-Type'].to_s
    description = " (#{content_type.presence || 'no content type'}, #{body.bytesize} bytes"
    unless content_type.include?('json')
      description << ": #{body.strip.gsub(/\s+/, ' ')[0, 200].inspect}"
    end
    description << ")"
  end
end
