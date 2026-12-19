# Sourced by each provisioning service with its own runtime directory.
device=/dev/disk/by-label/AGENTSEED
seed=$RUNTIME_DIRECTORY

for _ in {1..100}; do
  if [ -b "$device" ]; then break; fi
  sleep 0.1
done

if [ ! -b "$device" ]; then
  echo "Attach the AGENTSEED ISO and reboot." >&2
  exit 1
fi

mount -t iso9660 -o ro,nosuid,nodev,noexec "$device" "$seed"
trap 'umount "$seed"' EXIT
