class SyncAllSourcesJob < ApplicationJob
  queue_as :default

  def perform
    DestinationSource.where(scheduled_sync: true).each do |destination_source|
      unless destination_source.syncable?
        Rails.logger.warn "Skipping scheduled sync for source #{destination_source.id} - #{destination_source.name}: missing or invalid URL"
        next
      end
      SyncSourceJob.perform_later(destination_source.id)
    end
  end
end
