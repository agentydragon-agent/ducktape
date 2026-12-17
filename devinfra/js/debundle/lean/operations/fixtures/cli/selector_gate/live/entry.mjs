let balance = 2;
const credit = (amount) => {
  balance += amount;
};
const posted = credit(3);
const snapshot = balance;
export { balance as total, balance as available, credit, snapshot };
