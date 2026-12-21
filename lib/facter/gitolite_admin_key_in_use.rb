# frozen_string_literal: true

# True if the gitolite user "admin", the bootstrap key, is granted rights in the
# compiled gitolite configuration.
Facter.add(:gitolite_admin_key_in_use) do
  setcode do
    Dir.glob(['/home/*/.gitolite/conf/gitolite.conf', '/root/.gitolite/conf/gitolite.conf']).any? do |conf|
      File.foreach(conf).any? { |line| line.sub(/#.*/, '').match?(/(^|[\s=])admin(\s|$)/) }
    end
  end
end
