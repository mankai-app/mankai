function log(...values) {
  return post("log", { message: values.join(" ") });
}

console.log = (...values) => {
  log(...values).catch(() => {});
};
