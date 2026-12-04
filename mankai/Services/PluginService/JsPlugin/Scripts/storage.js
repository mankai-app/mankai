async function getValue(key) {
  return (await post("getValue", { key })) ?? null;
}

function setValue(key, value) {
  return post("setValue", { key, value });
}

function removeValue(key) {
  return post("removeValue", { key });
}
