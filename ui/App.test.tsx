import { expect, open, test } from "nsh/test";

test("shows skeleton title and backend line", async () => {
  const app = await open("./App.tsx");
  expect(app.texts()).toContain("FGO 自动化 · fgo-next");
});
