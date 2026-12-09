export type PhoneCountry = {
  iso2: string;
  name: string;
  dialCode: string;
  flag: string;
};

export const PHONE_COUNTRIES: PhoneCountry[] = [
  ["AF","Afghanistan","+93","🇦🇫"],["AL","Albania","+355","🇦🇱"],["DZ","Algeria","+213","🇩🇿"],
  ["AR","Argentina","+54","🇦🇷"],["AM","Armenia","+374","🇦🇲"],["AU","Australia","+61","🇦🇺"],
  ["AT","Austria","+43","🇦🇹"],["AZ","Azerbaijan","+994","🇦🇿"],["BH","Bahrain","+973","🇧🇭"],
  ["BD","Bangladesh","+880","🇧🇩"],["BE","Belgium","+32","🇧🇪"],["BR","Brazil","+55","🇧🇷"],
  ["CA","Canada","+1","🇨🇦"],["CL","Chile","+56","🇨🇱"],["CN","China","+86","🇨🇳"],
  ["CO","Colombia","+57","🇨🇴"],["HR","Croatia","+385","🇭🇷"],["CY","Cyprus","+357","🇨🇾"],
  ["CZ","Czechia","+420","🇨🇿"],["DK","Denmark","+45","🇩🇰"],["EG","Egypt","+20","🇪🇬"],
  ["FI","Finland","+358","🇫🇮"],["FR","France","+33","🇫🇷"],["GE","Georgia","+995","🇬🇪"],
  ["DE","Germany","+49","🇩🇪"],["GR","Greece","+30","🇬🇷"],["HK","Hong Kong","+852","🇭🇰"],
  ["IN","India","+91","🇮🇳"],["ID","Indonesia","+62","🇮🇩"],["IQ","Iraq","+964","🇮🇶"],
  ["IR","Iran","+98","🇮🇷"],["IE","Ireland","+353","🇮🇪"],["IL","Israel","+972","🇮🇱"],
  ["IT","Italy","+39","🇮🇹"],["JP","Japan","+81","🇯🇵"],["JO","Jordan","+962","🇯🇴"],
  ["KZ","Kazakhstan","+7","🇰🇿"],["KW","Kuwait","+965","🇰🇼"],["LB","Lebanon","+961","🇱🇧"],
  ["MY","Malaysia","+60","🇲🇾"],["MX","Mexico","+52","🇲🇽"],["MA","Morocco","+212","🇲🇦"],
  ["NL","Netherlands","+31","🇳🇱"],["NZ","New Zealand","+64","🇳🇿"],["NG","Nigeria","+234","🇳🇬"],
  ["NO","Norway","+47","🇳🇴"],["OM","Oman","+968","🇴🇲"],["PK","Pakistan","+92","🇵🇰"],
  ["PH","Philippines","+63","🇵🇭"],["PL","Poland","+48","🇵🇱"],["PT","Portugal","+351","🇵🇹"],
  ["QA","Qatar","+974","🇶🇦"],["RO","Romania","+40","🇷🇴"],["RU","Russia","+7","🇷🇺"],
  ["SA","Saudi Arabia","+966","🇸🇦"],["SG","Singapore","+65","🇸🇬"],["ZA","South Africa","+27","🇿🇦"],
  ["KR","South Korea","+82","🇰🇷"],["ES","Spain","+34","🇪🇸"],["SE","Sweden","+46","🇸🇪"],
  ["CH","Switzerland","+41","🇨🇭"],["SY","Syria","+963","🇸🇾"],["TW","Taiwan","+886","🇹🇼"],
  ["TH","Thailand","+66","🇹🇭"],["TR","Türkiye","+90","🇹🇷"],["UA","Ukraine","+380","🇺🇦"],
  ["AE","United Arab Emirates","+971","🇦🇪"],["GB","United Kingdom","+44","🇬🇧"],["US","United States","+1","🇺🇸"],
  ["VN","Vietnam","+84","🇻🇳"],
].map(([iso2, name, dialCode, flag]) => ({ iso2, name, dialCode, flag }));

export const DEFAULT_PHONE_COUNTRY = "IR";

export function getPhoneCountry(iso2: string | null | undefined): PhoneCountry {
  return PHONE_COUNTRIES.find((country) => country.iso2 === iso2) ??
    PHONE_COUNTRIES.find((country) => country.iso2 === DEFAULT_PHONE_COUNTRY)!;
}

/**
 * Converts a user-entered national or international number into E.164 form.
 * For national-format input, the selected country determines the calling code.
 */
export function normalizePhoneToE164(raw: string, countryIso2: string): string | null {
  const value = raw.trim();
  if (!value) return null;

  const digits = value.replace(/\D/g, "");
  if (!digits) return null;

  let internationalDigits: string;
  if (value.startsWith("+")) {
    internationalDigits = digits;
  } else if (value.startsWith("00")) {
    internationalDigits = digits.slice(2);
  } else {
    const callingCode = getPhoneCountry(countryIso2).dialCode.slice(1);
    const alreadyHasCallingCode = digits.startsWith(callingCode) && digits.length > callingCode.length + 5;
    internationalDigits = alreadyHasCallingCode ? digits : callingCode + digits.replace(/^0+/, "");
  }

  if (!/^[1-9]\d{6,14}$/.test(internationalDigits)) return null;
  return `+${internationalDigits}`;
}

export function formatNationalPhoneInput(phone: string | null | undefined, countryIso2: string): string {
  if (!phone) return "";
  const digits = phone.replace(/\D/g, "");
  const callingCode = getPhoneCountry(countryIso2).dialCode.slice(1);
  if (digits.startsWith(callingCode)) return digits.slice(callingCode.length);
  return phone.replace(/^\+/, "");
}
