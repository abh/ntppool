class d extends Error {
}
function a(o, e, t) {
  const s = { Name: o, Points: e, Netspeed: 0, Ratio: 0 };
  return typeof t == "number" && t > 0 && (s.Netspeed = t, s.Ratio = e / t), s;
}
function c(o, e) {
  const t = [];
  for (const s of o)
    if ((t.length < 2 || s.Count > 5) && t.push(e(s)), t.length >= 5)
      break;
  return t;
}
function l(o) {
  return typeof o == "object" && o !== null;
}
function h(o, e) {
  if (l(e) && Array.isArray(e.Zones) && l(e.Global)) {
    const t = e;
    return {
      ServerIP: o,
      Global: a("Global", t.Global.Points, void 0),
      TopCCs: c(t.Zones, (s) => a(s.Zone, s.Points, s.Netspeed)),
      PointSymbol: t.PointSymbol,
      Heading: "Top zones"
    };
  }
  if (l(e) && Array.isArray(e.Server)) {
    const t = e;
    let s = a("Global", 0, void 0);
    const i = [];
    for (const r of t.Server)
      r.CC === "" ? s = a("Global", r.Points, r.Netspeed) : i.push(r);
    return {
      ServerIP: o,
      Global: s,
      TopCCs: c(i, (r) => a(r.CC, r.Points, r.Netspeed)),
      PointSymbol: t.PointSymbol,
      Heading: "Top Countries"
    };
  }
  throw new Error("unexpected response");
}
class p extends HTMLElement {
  serverip = "";
  verbose = !1;
  apiurl = "";
  sectionId = "";
  debug = !1;
  hasInitialLoad = !1;
  constructor() {
    super();
  }
  static get observedAttributes() {
    return ["serverip", "verbose", "apiurl", "section"];
  }
  attributeChangedCallback(e, t, s) {
    switch (e) {
      case "serverip":
        this.serverip = s || "", this.isConnected && t !== s && this.hasInitialLoad && this.fetchAndRender();
        break;
      case "verbose":
        this.verbose = s === "true";
        break;
      case "apiurl":
        this.apiurl = s || "";
        break;
      case "section":
        this.sectionId = s || "";
        break;
    }
  }
  connectedCallback() {
    this.render(), this.serverip && (this.fetchAndRender(), this.hasInitialLoad = !0);
  }
  get defaultApiUrl() {
    return "https://data-api.ntppool.dev/api/server/dns/answers/";
  }
  async getMetrics(e) {
    if (e === "")
      throw new Error("missing server IP");
    const t = this.apiurl || this.defaultApiUrl, s = t.endsWith("/") ? t + e : t + "/" + e, i = await fetch(s);
    if (i.ok)
      return h(e, await i.json());
    throw i.status === 404 ? new d("Server not found") : new Error("Failed to load server metrics");
  }
  async fetchAndRender() {
    if (this.serverip) {
      this.renderLoading();
      try {
        const e = await this.getMetrics(this.serverip);
        this.renderMetrics(e);
      } catch (e) {
        this.renderError(e), this.showSection(!(e instanceof d));
      }
    }
  }
  // showSection toggles the page element named by the "section" attribute.
  // The page keeps it hidden until there is data worth showing.
  showSection(e) {
    if (!this.sectionId)
      return;
    const t = document.getElementById(this.sectionId);
    t && (t.hidden = !e);
  }
  escapeHtml(e) {
    const t = document.createElement("div");
    return t.textContent = e, t.innerHTML;
  }
  render() {
    this.innerHTML = "<p>Initializing...</p>";
  }
  renderLoading() {
    this.innerHTML = "<p>Loading metrics</p>";
  }
  renderError(e) {
    const t = "Unable to load server metrics";
    this.innerHTML = `<p class="server-points__error">${t}</p>`;
  }
  renderMetrics(e) {
    const t = e.Global.Points > 2 ? 2 : 3, s = this.escapeHtml(e.PointSymbol), i = e.TopCCs.some((n) => n.Points > 0);
    this.showSection(i || e.Global.Points > 0);
    let r = `
      <p>
        Global points ${e.Global.Points.toFixed(t)}${s}
      </p>
    `;
    i && (r += `
        <table class="server-points__table">
          <thead>
            <tr>
              <th class="server-points__th" colspan="3">
                ${e.Heading}
                ${this.verbose ? `(${this.escapeHtml(e.ServerIP)})` : ""}
              </th>
            </tr>
          </thead>
          <tbody>
            ${e.TopCCs.map((n) => `
              <tr>
                <td class="server-points__td">${this.escapeHtml(n.Name === "@" ? "global" : n.Name)}</td>
                <td class="server-points__td">
                  ${n.Points.toFixed(t)}
                  ${s}
                </td>
                ${n.Netspeed > 0 ? `
                  <td class="server-points__td">
                    ${n.Netspeed.toFixed(t)}
                    ${s} (${n.Ratio.toFixed(2)}x)
                  </td>
                ` : ""}
              </tr>
            `).join("")}
          </tbody>
        </table>
      `), this.debug && (r += `<code class="server-points__debug">${JSON.stringify(e, null, 2)}</code>`), this.innerHTML = r;
  }
}
customElements.define("server-points", p);
//# sourceMappingURL=server-points.js.map
