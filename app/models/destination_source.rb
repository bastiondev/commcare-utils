class DestinationSource < ApplicationRecord
  include TableWritable

  # Map meta properties to properties:
  META_PROPERTIES_MAP = {
    'case_id' => 'caseid',
    "opened_by" => "opened_by_user_id",
    "closed_by" => "closed_by_user_id",
    'date_modified' => 'last_modified_date',
    'server_date_modified' => 'server_last_modified_date',
    'indexed_on' => 'indexed_on_date',
    'closed' => 'closed',
    'date_closed' => 'closed_date',
  }
  PROPERITES_MAP = {
    'date_opened' => 'opened_date'
  }

  # Raised when a sync is attempted without a usable source URL. Retrying
  # can't fix this, so SyncSourceJob discards it.
  class InvalidUrlError < StandardError; end

  belongs_to :destination

  before_create :set_default_sensitive_fields

  normalizes :url, with: ->(url) { url.strip }

  validates :name, presence: true
  validates :key_column, presence: true
  validates :table_name, presence: true
  validates :destination_id, presence: true
  validates :url, presence: { message: "is required when daily sync is enabled" }, if: :scheduled_sync?
  validate :url_is_valid_https, if: -> { url.present? }

  # parse_source always connects with SSL, so only https URLs can be synced
  def self.valid_source_url? url
    uri = URI.parse(url.to_s.strip)
    uri.is_a?(URI::HTTPS) && uri.host.present?
  rescue URI::InvalidURIError
    false
  end

  def syncable?
    self.class.valid_source_url?(url)
  end

  # Sync a single case from CommCare, formatted in JSON from the API
  # Example
  # {"domain":"tt-patient-tracker","case_id":"2a4061f3-8d9a-4bb0-9f87-5b02133dbfc7","case_type":"Patient","case_name":"ggg","external_id":"","owner_id":"50c884ce835c44b4b727611689c462bb","date_opened":"2019-04-29T15:13:03.088000Z","last_modified":"2021-05-20T12:28:05.796000Z","server_last_modified":"2021-05-20T12:28:12.885737Z","indexed_on":"2021-05-20T12:28:21.019396Z","closed":true,"date_closed":"2021-05-20T12:28:05.796000Z","properties":{"age":"30","patient_district_id":"a8865b8249ee4c55b1d10245c008fe91","patient_district_name":"Beta 1","patient_id":"AA4V5","patient_id_manual_entry_not_found":"1","patient_phone_owner":"patient","patient_region_id":"da0b274a8d9c491784f71500c73536ad","patient_region_name":"Beta","patient_village_name":"GG","phone_contact":"patient","phone_number":"444","registration_notes":"","sex":"male","patient_close":"1","patient_close_date":"2021-05-20","patient_close_notes":"","patient_close_personnel":"Babel","patient_close_reason":"duplicate_record"},"indices":{"parent":{"case_id":"b2292c98-6acf-47b3-aff4-ada6a5340c82","case_type":"Surgery_Session","relationship":"child"}}}
  def sync_case case_data, owner={}, opened_by_user={}, closed_by_user={}
    properties = case_data['properties']
    properties_to_upsert = properties.dup
    # Copy in meta properties needed
    META_PROPERTIES_MAP.each do |meta_property, property|
      properties_to_upsert[property] = case_data[meta_property]
    end
    # Replace properties with mapped names
    PROPERITES_MAP.each do |old_name, new_name|
      if properties_to_upsert[old_name].present?
        properties_to_upsert[new_name] = properties_to_upsert.delete(old_name)
      end
    end
    # Copy in owner data if present
    if owner
      properties_to_upsert['owner_name'] = owner['name'] if owner['name'].present?
    end
    
    # Copy in user data if present
    if opened_by_user
      # Copy username up to '@' symbol to avoid email addresses
      username = opened_by_user['username']
      properties_to_upsert['opened_by_username'] = username.split('@').first if username.present?
    end
    if closed_by_user
      # Copy username up to '@' symbol to avoid email addresses
      username = closed_by_user['username']
      properties_to_upsert['closed_by_username'] = username.split('@').first if username.present?
    end
    # One-way hash sensitive fields
    (sensitive_fields || '').split(',').map(&:strip).each do |field|
      if properties[field].present?
        puts "Processing sensitive field: #{field}, value: #{properties[field]}"
        properties_to_upsert["#{field} *sensitive*"] = Digest::SHA256.hexdigest(properties[field] || '')[0, 15]
      end
    end
    # Handle indices
    indices = case_data['indices']
    indices.each do |index_name, index_data|
      properties_to_upsert["indices.#{index_data['case_type']}"] = index_data['case_id']
    end
    with_writer do
      ensure_table properties_to_upsert.keys
      upsert_row properties_to_upsert.keys, properties_to_upsert.values, DateTime.now
    end
  end

  def sync_source
    raise InvalidUrlError, "Destination source #{id} has a missing or invalid URL: #{url.inspect}" unless syncable?

    headers = nil
    start_time = DateTime.now
    num_rows = 0
    with_writer do
      parse_source do |row|
        unless headers
          headers = sanitize_headers row
          ensure_table headers, true
        else
          upsert_row headers, row, start_time
          num_rows = num_rows + 1
        end
      end
      if num_rows > 0
        Rails.logger.info "Synced #{num_rows} rows from destination source #{id}"
        delete_rows_updated_before start_time
      end
    end
    return num_rows
  end
  
  private

  def set_default_sensitive_fields
    self.sensitive_fields ||= ENV['DEFAULT_SENSITIVE_FIELDS']
  end

  def url_is_valid_https
    unless self.class.valid_source_url?(url)
      errors.add(:url, "must be a valid https:// URL")
    end
  end

end
