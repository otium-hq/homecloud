// Plays Backblaze's own API (backblaze.com/apidocs), in front of a storage server that keeps every version of a file. A new
// key may do there what its caller asked for and nothing else. It prints each request, without the sign-in.
import http from "node:http";
import { execFileSync } from "node:child_process";

const S3 = "http://127.0.0.1:7070";
// What each right opens on the S3 side: backblaze.com/docs/cloud-storage-s3-compatible-app-keys
const OPENS = {
  listBuckets: ["ListBucket"],
  readBuckets: ["GetBucketLocation", "GetBucketVersioning"],
  listFiles: ["ListBucket", "ListBucketVersions", "ListBucketMultipartUploads"],
  readFiles: ["GetObject", "GetObjectVersion"],
  writeFiles: ["PutObject", "DeleteObject", "AbortMultipartUpload", "ListMultipartUploadParts"],
  deleteFiles: ["DeleteObjectVersion"],
  writeBuckets: ["PutBucketVersioning", "PutLifecycleConfiguration"],
};
const KEYS = { "master-id:master-key": [...Object.keys(OPENS), "writeKeys"], "small-id:small-key": ["listBuckets", "listFiles"] };
const put = (path, body) =>
  execFileSync("curl", ["-sS", "--fail-with-body", "--aws-sigv4", "aws:amz:us-west-004:s3", "--user", "root:root-secret", "-X", "PUT", S3 + path, "-d", body]);

const CALLS = {
  b2_create_bucket({ bucketName }) {
    put(`/${bucketName}`, "<CreateBucketConfiguration><LocationConstraint>us-west-004</LocationConstraint></CreateBucketConfiguration>");
    put(`/${bucketName}?versioning`, "<VersioningConfiguration><Status>Enabled</Status></VersioningConfiguration>");
    return { accountId: "account", bucketId: `id-of-${bucketName}`, bucketName };
  },
  b2_create_key({ keyName, bucketIds, capabilities }) {
    const bucket = bucketIds[0].replace("id-of-", "");
    const key = { applicationKeyId: "home-id", applicationKey: "home-secret", keyName, capabilities };
    execFileSync("versitygw", ["admin", "--access", "root", "--secret", "root-secret", "--region", "us-west-004", "--endpoint-url", S3,
      "create-user", "--access", key.applicationKeyId, "--secret", key.applicationKey, "--role", "user"]);
    const Action = capabilities.flatMap((right) => OPENS[right]).map((action) => `s3:${action}`);
    const Resource = [`arn:aws:s3:::${bucket}`, `arn:aws:s3:::${bucket}/*`];
    put(`/${bucket}?policy`, JSON.stringify({ Version: "2012-10-17", Statement: [{ Effect: "Allow", Principal: key.applicationKeyId, Action, Resource }] }));
    return key;
  },
};

http.createServer((req, res) => {
  let body = "";
  req.on("data", (part) => (body += part));
  req.on("end", () => {
    const call = req.url.replace("/b2api/v4/", "");
    const answer = (status, reply) => res.writeHead(status, { "content-type": "application/json" }).end(JSON.stringify(reply));
    console.log(call, body);
    if (call === "b2_authorize_account") {
      const capabilities = KEYS[Buffer.from((req.headers.authorization ?? "").replace("Basic ", ""), "base64")];
      if (!capabilities) return answer(401, { status: 401, code: "unauthorized", message: "" });
      const storageApi = { apiUrl: "https://api004.backblazeb2.com", s3ApiUrl: "https://s3.us-west-004.backblazeb2.com", allowed: { capabilities } };
      return answer(200, { accountId: "account", authorizationToken: `signed-in-as-${capabilities.length}`, apiInfo: { storageApi } });
    }
    if (req.headers.authorization !== `signed-in-as-${KEYS["master-id:master-key"].length}`) return answer(401, { status: 401, code: "bad_auth_token", message: "" });
    answer(200, CALLS[call](JSON.parse(body)));
  });
}).listen(7071);
