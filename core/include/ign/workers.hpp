// Threads that calculate in the background.
#pragma once

#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <thread>
#include <vector>

namespace ign {

class Workers {
public:
	explicit Workers(int count = 0); // 0: most of the processor, but not all of it.
	~Workers(); // Waits for the work that has begun, and drops the rest.
	Workers(const Workers &) = delete;
	Workers &operator=(const Workers &) = delete;

	int count() const { return static_cast<int>(threads.size()); }
	void add(std::function<void()> work);

private:
	std::vector<std::thread> threads;
	std::deque<std::function<void()>> queue;
	std::mutex mutex;
	std::condition_variable wake;
	bool ending = false;
};

} // namespace ign
