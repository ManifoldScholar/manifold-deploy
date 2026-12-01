#!/bin/sh
set -e

BUCKET="${UPLOAD_BUCKET:-manifold-storage}"
CONFIG=/etc/seaweedfs/s3.json

# Written at boot from the injected secrets so credentials never live in a
# committed file. The anonymous Read identity makes stored assets publicly
# fetchable through the proxy without per-object ACLs.
cat > "$CONFIG" <<JSON
{
  "identities": [
    {
      "name": "manifold",
      "credentials": [
        { "accessKey": "${S3_ACCESS_KEY_ID}", "secretKey": "${S3_SECRET_ACCESS_KEY}" }
      ],
      "actions": ["Admin", "Read", "Write", "List", "Tagging"]
    },
    { "name": "anonymous", "actions": ["Read"] }
  ]
}
JSON

weed server -s3 -dir=/data -s3.config="$CONFIG" -s3.allowedOrigins=* &
server_pid=$!

# weed shell exits 0 once it connects, so this retries until the master is up and
# runs once; an existing bucket on restart is a no-op rather than a failure.
until echo "s3.bucket.create -name ${BUCKET}" | weed shell >/dev/null 2>&1; do
  sleep 1
done

wait "$server_pid"
