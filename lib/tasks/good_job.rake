namespace :good_job do
  desc "Discard unfinished SyncSourceJobs whose source is missing or has an invalid URL (DRY_RUN=1 to preview)"
  task discard_invalid_source_syncs: :environment do
    dry_run = ENV["DRY_RUN"].present?
    discarded = 0

    GoodJob::Job.unfinished.where(job_class: "SyncSourceJob").find_each do |job|
      source_id = job.serialized_params.dig("arguments", 0)
      source = DestinationSource.find_by(id: source_id)
      next if source&.syncable?

      reason = source ? "Source #{source_id} has a missing or invalid URL: #{source.url.inspect}" : "Source #{source_id} no longer exists"
      puts "#{dry_run ? '[dry run] would discard' : 'Discarding'} job #{job.id}: #{reason}"
      next if dry_run

      begin
        job.discard_job(reason)
        discarded += 1
      rescue => e
        puts "  could not discard job #{job.id} (#{e.class}: #{e.message})"
      end
    end

    puts "Discarded #{discarded} job(s)" unless dry_run
  end
end
