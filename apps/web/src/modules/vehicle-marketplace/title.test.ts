import { describe, expect, it } from "vitest";
import { vehicleRoute, vehicleTitle } from "./title";

describe("vehicleTitle", () => {
  it("uses whatever of year, make and model is given", () => {
    expect(vehicleTitle({ year: 2019, make: "Honda", model: "Odyssey" }, "Cargo car")).toBe("2019 Honda Odyssey");
    expect(vehicleTitle({ year: null, make: " Toyota ", model: "" }, "Cargo car")).toBe("Toyota");
    expect(vehicleTitle({ year: 2020, make: null, model: null, origin: "Toronto" }, "Cargo car")).toBe("2020");
  });
  it("falls back to the route, then to the plain label", () => {
    expect(vehicleTitle({ origin: "Toronto", destination: "Lagos" }, "Voiture cargo")).toBe("Voiture cargo: Toronto → Lagos");
    expect(vehicleTitle({ destination: "Abuja" }, "Cargo car")).toBe("Cargo car: Abuja");
    expect(vehicleTitle({}, "Cargo car")).toBe("Cargo car");
    expect(vehicleRoute({ origin: "Toronto", destination: null })).toBe("Toronto");
  });
});
