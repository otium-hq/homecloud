// Prints a top-up nudge when the DeepSeek balance drops below the threshold (USD, first arg); silent otherwise.
// Runs inside the gateway, which already holds the key in its secrets file.
const THRESHOLD_USD = Number(process.argv[2]);
const KEY = require("/home/node/.openclaw/secrets.json").deepseek;

fetch("https://api.deepseek.com/user/balance", { headers: { Authorization: `Bearer ${KEY}` } })
  .then((r) => r.json())
  .then((d) => {
    const usd = d.balance_infos.find((b) => b.currency === "USD");
    if (Number(usd.total_balance) < THRESHOLD_USD) {
      console.log(`DeepSeek is down to $${usd.total_balance}. Top up: https://platform.deepseek.com/top_up`);
    }
  });
